import UIKit
import UniformTypeIdentifiers
import SharedKit

/// Panneau GIF (KLIPY). Un clavier ne peut pas insérer d'image : toucher un GIF le copie,
/// le clavier revient aux lettres et il reste à le coller dans le champ (appui long › Coller).
@MainActor
@Observable
final class GIFController: KeyboardSearchField {
    enum Status: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    private let state: KeyboardState
    /// Après la copie : retour au clavier (branché sur `KeyboardActionHandler.showPanel`).
    @ObservationIgnored var onCopied: (() -> Void)?

    private(set) var items: [GIFItem] = []
    private(set) var status: Status = .idle
    private(set) var hasKey = false
    /// Recherche affichée ; vide = tendances.
    private(set) var query = ""
    /// Recherche en cours de saisie sur les touches (curseur et sélection comme la demande ✨).
    private(set) var search: EditableLine?
    /// GIF en cours de téléchargement pour la copie.
    private(set) var copyingID: String?
    /// « GIF copié » affiché quelques secondes dans la barre du haut.
    private(set) var showsCopiedNotice = false

    @ObservationIgnored private var next: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var copyTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    init(state: KeyboardState) {
        self.state = state
    }

    // MARK: Panneau

    func open() {
        hasKey = state.hasFullAccess && GIFClient.keyStore.hasKey
        state.panel = .gif
        if hasKey, items.isEmpty || status != .loaded { load(reset: true) }
    }

    /// Clavier caché : on arrête les téléchargements et on oublie la recherche en cours.
    func close() {
        loadTask?.cancel()
        copyTask?.cancel()
        copyingID = nil
        search = nil
        if state.panel == .gif { state.panel = .keys }
    }

    func retry() { load(reset: true) }

    /// Page suivante quand la fin de la grille approche.
    func loadMoreIfNeeded(after item: GIFItem) {
        guard next != nil, status == .loaded, let index = items.firstIndex(of: item),
              index >= items.count - 8 else { return }
        load(reset: false)
    }

    private func load(reset: Bool) {
        guard let key = GIFClient.keyStore.read(), !key.isEmpty else {
            status = .failed(GIFError.missingKey.localizedDescription)
            return
        }
        loadTask?.cancel()
        if reset {
            items = []
            next = nil
        }
        status = .loading
        let query = query, position = reset ? nil : next
        loadTask = Task { [weak self] in
            do {
                let page = try await GIFClient.page(query: query, key: key, position: position)
                guard !Task.isCancelled, let self else { return }
                // Une page peut répéter des GIF déjà affichés : identifiants uniques pour la grille.
                let known = Set(self.items.map(\.id))
                self.items += page.items.filter { !known.contains($0.id) }
                self.next = page.next
                self.status = .loaded
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.status = .failed(Self.describe(error))
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? GIFError { return error.localizedDescription }
        if (error as? URLError)?.code == .notConnectedToInternet { return tr("Pas de connexion Internet.") }
        return tr("Chargement impossible. Réessayez.")
    }

    // MARK: Copie

    func copy(_ item: GIFItem) {
        guard copyingID == nil else { return }
        copyingID = item.id
        copyTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: item.share)
                guard !Task.isCancelled, let self else { return }
                UIPasteboard.general.setData(data, forPasteboardType: UTType.gif.identifier)
                self.copyingID = nil
                self.onCopied?()
                self.showNotice()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.copyingID = nil
                self.status = .failed(tr("Téléchargement du GIF impossible. Réessayez."))
            }
        }
    }

    private func showNotice() {
        showsCopiedNotice = true
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.showsCopiedNotice = false
        }
    }

    func dismissNotice() {
        noticeTask?.cancel()
        showsCopiedNotice = false
    }

    // MARK: Recherche (tapée sur les touches)

    var isSearching: Bool { search != nil }

    func startSearch() {
        search = EditableLine(query)
        state.panel = .keys
        state.assign(\.mode, .letters)
        state.assign(\.shift, .off)
    }

    func appendToSearch(_ text: String) {
        search?.insert(text)
        if state.shift == .on { state.assign(\.shift, .off) }
    }

    func deleteInSearch() {
        search?.deleteBackward()
    }

    func moveInSearch(characters: Int, words: Int) {
        if words != 0 { search?.moveCaret(words: words) } else { search?.moveCaret(by: characters) }
    }

    func editSearch(_ change: (inout EditableLine) -> Void) {
        guard var line = search else { return }
        change(&line)
        search = line
    }

    /// Retour / ➤ : lance la recherche (vide = tendances) ; `returnToPanel` faux = abandon.
    func endSearch(returnToPanel: Bool) {
        guard let line = search else { return }
        search = nil
        guard returnToPanel else { return }
        query = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.panel = .gif
        load(reset: true)
    }

    func cancelSearch() {
        search = nil
        state.panel = .gif
    }

    /// ✕ de l'en-tête : retour aux tendances.
    func clearQuery() {
        query = ""
        load(reset: true)
    }
}
