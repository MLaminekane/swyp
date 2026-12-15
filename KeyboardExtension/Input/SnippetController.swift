import UIKit
import SharedKit

/// Snippets dans le clavier : expansion des raccourcis, annulation, suggestions dans la barre,
/// panneau et recherche.
///
/// La bibliothèque est dans l'App Group : sans Accès complet, le clavier ne peut pas la lire
/// (le panneau l'explique et l'expansion est désactivée).
@MainActor
@Observable
final class SnippetController: KeyboardSearchField {
    private let state: KeyboardState
    @ObservationIgnored weak var controller: UIInputViewController?
    /// Appelé après une expansion asynchrone ({presse-papiers}) pour rafraîchir majuscule et barre.
    @ObservationIgnored var onTextChanged: (() -> Void)?

    @ObservationIgnored private var store: SnippetStore?
    @ObservationIgnored private var expansionTask: Task<Void, Never>?
    private(set) var snippets: [Snippet] = []
    @ObservationIgnored private var matcher = SnippetMatcher(shortcuts: [])
    @ObservationIgnored private var byShortcut: [String: Snippet] = [:]
    /// Premiers caractères des raccourcis qui commencent par un signe (« ; », « / »…).
    @ObservationIgnored private var triggerCharacters: Set<Character> = []

    // Recherche
    private(set) var searchQuery: String?
    private(set) var searchResults: [Snippet] = []
    var isSearching: Bool { searchQuery != nil }

    // Annulation : retour arrière juste après une expansion → le raccourci revient.
    private struct Expansion {
        let inserted: String
        let restored: String
        let shortcut: String
    }
    @ObservationIgnored private var pendingUndo: Expansion?
    /// Raccourci qu'on vient de restaurer : pas de nouvelle expansion au séparateur suivant.
    @ObservationIgnored private var suppressedShortcut: String?
    /// Mot en cours remplacé quand on touche une suggestion de snippet dans la barre.
    @ObservationIgnored private var suggestionToken: String?

    init(state: KeyboardState) {
        self.state = state
    }

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    var isAvailable: Bool { state.hasFullAccess }
    private var expansionEnabled: Bool { isAvailable && state.settings.snippetExpansionEnabled && !matcher.isEmpty }

    // MARK: Chargement

    /// À l'apparition du clavier : les snippets ont pu changer dans l'app.
    func reload() {
        guard isAvailable else {
            snippets = []
            matcher = SnippetMatcher(shortcuts: [])
            byShortcut = [:]
            triggerCharacters = []
            return
        }
        if store == nil, let url = SnippetStore.sharedURL { store = try? SnippetStore(url: url) }
        snippets = store?.all() ?? []
        byShortcut = Dictionary(snippets.filter { !$0.shortcut.isEmpty }.map { ($0.shortcut.lowercased(), $0) },
                                uniquingKeysWith: { first, _ in first })
        matcher = SnippetMatcher(shortcuts: Array(byShortcut.keys))
        triggerCharacters = Set(byShortcut.keys.compactMap(\.first).filter { !$0.isLetter && !$0.isNumber })
    }

    // MARK: Expansion

    func endSession() {
        expansionTask?.cancel()
        expansionTask = nil
        suppressedShortcut = nil
        suggestionToken = nil
        forgetUndo()
    }

    /// Après une frappe : un raccourci complet qui commence par un signe se développe tout de suite.
    func expandAfterTyping() -> Bool {
        guard expansionEnabled, let proxy,
              let shortcut = matcher.immediateShortcut(before: proxy.documentContextBeforeInput),
              let snippet = byShortcut[shortcut] else { return false }
        expand(snippet, tailLength: shortcut.count, separator: "", shortcut: shortcut)
        return true
    }

    /// Avant un séparateur (espace, ponctuation, retour) : si le mot qui se termine est un raccourci,
    /// il est développé et le séparateur ajouté. Renvoie vrai si le séparateur a été inséré ici.
    func expandBeforeSeparator(_ separator: String) -> Bool {
        let suppressed = suppressedShortcut
        suppressedShortcut = nil
        guard expansionEnabled, let proxy,
              let shortcut = matcher.completedShortcut(before: proxy.documentContextBeforeInput),
              shortcut != suppressed,
              let snippet = byShortcut[shortcut] else { return false }
        expand(snippet, tailLength: shortcut.count, separator: separator, shortcut: shortcut)
        return true
    }

    /// Suggestion de snippet touchée dans la barre : remplace le mot en cours (« ;ad »).
    func expandFromSuggestion(id: String) {
        guard let snippet = snippets.first(where: { $0.id == id }) else { return }
        let token = suggestionToken ?? ""
        suggestionToken = nil
        expand(snippet, tailLength: token.count, separator: "", shortcut: snippet.shortcut.lowercased())
    }

    /// Snippet choisi dans le panneau ou la recherche : inséré au curseur.
    func insert(_ snippet: Snippet) {
        expand(snippet, tailLength: 0, separator: "", shortcut: nil)
    }

    /// `tailLength` : caractères tapés à remplacer (le raccourci). Le rendu ne lit le presse-papiers
    /// que si le snippet le demande, et jamais sur le fil principal.
    private func expand(_ snippet: Snippet, tailLength: Int, separator: String, shortcut: String?) {
        guard isAvailable, let proxy else { return }
        expansionTask?.cancel()
        let typed = String((proxy.documentContextBeforeInput ?? "").suffix(tailLength))
        guard SnippetRenderer.needsClipboard(snippet.content) else {
            let rendered = SnippetRenderer.render(snippet.content)
            replace(deleting: typed, separator: separator, restored: typed + separator,
                    with: rendered, snippet: snippet, shortcut: shortcut)
            return
        }
        // Lecture asynchrone : le séparateur est inséré tout de suite pour ne pas perdre la frappe,
        // puis effacé avec le raccourci et remis après le snippet.
        if !separator.isEmpty { proxy.insertText(separator) }
        guard let document = proxy.swypDocumentID else { return }
        expansionTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let clipboard = await PasteboardReader.readString()
            guard !Task.isCancelled, let self, self.isAvailable,
                  self.proxy?.swypDocumentID == document else { return }
            let rendered = SnippetRenderer.render(snippet.content, clipboard: clipboard ?? nil)
            self.replace(deleting: typed + separator, separator: separator, restored: typed + separator,
                         with: rendered, snippet: snippet, shortcut: shortcut)
            self.onTextChanged?()
        }
    }

    /// Efface `typed` (s'il est toujours juste avant le curseur), insère le rendu puis le séparateur.
    /// `restored` : ce qu'une annulation remettra (le raccourci tel que tapé, avec son séparateur).
    private func replace(deleting typed: String, separator: String, restored: String,
                         with rendered: RenderedSnippet, snippet: Snippet, shortcut: String?) {
        guard let proxy else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        // L'utilisateur a pu continuer à taper pendant la lecture du presse-papiers : on renonce.
        guard typed.isEmpty || before.lowercased().hasSuffix(typed.lowercased()) else { return }
        for _ in 0..<typed.count { proxy.deleteBackward() }

        // Curseur placé au milieu ({curseur}) : pas de séparateur, il tomberait au mauvais endroit.
        let inserted = rendered.text + (rendered.cursorOffsetFromEnd == 0 ? separator : "")
        proxy.insertText(inserted)
        if rendered.cursorOffsetFromEnd > 0 {
            proxy.adjustTextPosition(byCharacterOffset: -rendered.cursorOffsetFromEnd)
        }
        pendingUndo = (rendered.cursorOffsetFromEnd == 0 && shortcut != nil && !restored.isEmpty)
            ? Expansion(inserted: inserted, restored: restored, shortcut: shortcut ?? "")
            : nil
        store?.recordUse(id: snippet.id)
    }

    // MARK: Annulation

    /// Retour arrière juste après une expansion : le raccourci tapé revient.
    func undoExpansionIfPossible() -> Bool {
        guard let undo = pendingUndo, let proxy else { return false }
        pendingUndo = nil
        guard proxy.documentContextBeforeInput?.hasSuffix(undo.inserted) == true else { return false }
        for _ in 0..<undo.inserted.count { proxy.deleteBackward() }
        proxy.insertText(undo.restored)
        suppressedShortcut = undo.shortcut
        return true
    }

    func forgetUndo() {
        pendingUndo = nil
    }

    // MARK: Barre de suggestions

    /// Snippets proposés pendant la frappe d'un raccourci (« ;a » → Adresse, Anniversaire…).
    func barSuggestions() -> [Suggestion] {
        guard expansionEnabled, let proxy,
              let token = matcher.partialToken(before: proxy.documentContextBeforeInput) else {
            suggestionToken = nil
            return []
        }
        suggestionToken = token
        return matcher.shortcuts(withPrefix: token).prefix(3).compactMap { byShortcut[$0] }.map {
            Suggestion(text: $0.displayTitle, kind: .snippet, reference: $0.id)
        }
    }

    /// Le mot en cours est collé à un déclencheur de snippet (« ;ad ») : ni autocorrection ni apprentissage.
    func isTypingShortcut(before text: String?) -> Bool {
        guard !triggerCharacters.isEmpty, let text else { return false }
        let token = text.reversed().prefix { !$0.isWhitespace }
        return token.contains { triggerCharacters.contains($0) }
    }

    /// Caractère qui commence un raccourci : tapé depuis la page des chiffres, on revient aux lettres.
    func isTrigger(_ text: String) -> Bool {
        text.count == 1 && text.first.map(triggerCharacters.contains) == true
    }

    // MARK: Recherche

    func startSearch() {
        searchQuery = ""
        searchResults = snippets
        state.panel = .keys
        state.assign(\.mode, .letters)
        state.assign(\.shift, .off)
    }

    func endSearch(returnToPanel: Bool = true) {
        guard searchQuery != nil else { return }
        searchQuery = nil
        searchResults = []
        if returnToPanel { state.panel = .snippets }
    }

    func appendToSearch(_ text: String) {
        guard let query = searchQuery else { return }
        searchQuery = query + text
        searchResults = SnippetSearch.search(query + text, in: snippets)
    }

    func deleteInSearch() {
        guard let query = searchQuery else { return }
        if query.isEmpty {
            endSearch()
        } else {
            let updated = String(query.dropLast())
            searchQuery = updated
            searchResults = SnippetSearch.search(updated, in: snippets)
        }
    }
}
