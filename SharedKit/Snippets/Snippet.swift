import Foundation

/// Un snippet : texte réutilisable, inséré depuis le panneau du clavier
/// ou par son raccourci (ex. « ;adr »).
public struct Snippet: Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// Raccourci d'expansion (facultatif). Comparé sans tenir compte de la casse.
    public var shortcut: String
    /// Contenu, avec variables éventuelles : {date}, {heure}, {presse-papiers}, {curseur}.
    public var content: String
    public var uses: Int

    public init(id: String = UUID().uuidString, title: String, shortcut: String, content: String, uses: Int = 0) {
        self.id = id
        self.title = title
        self.shortcut = shortcut
        self.content = content
        self.uses = uses
    }

    /// Titre affiché : le titre, sinon le début du contenu.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let firstLine = content.split(separator: "\n").first.map(String.init) ?? content
        return String(firstLine.prefix(30))
    }
}

// MARK: - Variables

/// Résultat du rendu : texte à insérer et position du curseur ensuite.
public struct RenderedSnippet: Equatable, Sendable {
    public let text: String
    /// Nombre de caractères entre {curseur} et la fin du texte (0 : curseur à la fin).
    public let cursorOffsetFromEnd: Int
}

/// Remplace les variables d'un snippet.
public enum SnippetRenderer {
    /// Variables proposées dans l'app (nom dans la langue de l'interface ; les autres sont acceptés aussi).
    public static var variables: [(token: String, label: String)] { [
        (tr("{date}"), tr("Date du jour")),
        (tr("{heure}"), tr("Heure")),
        (tr("{presse-papiers}"), tr("Contenu du presse-papiers")),
        (tr("{curseur}"), tr("Position du curseur après l'insertion")),
    ] }

    private static let dateTokens = ["{date}", "{fecha}"]
    private static let timeTokens = ["{heure}", "{time}", "{hora}"]
    private static let clipboardTokens = ["{presse-papiers}", "{clipboard}", "{portapapeles}"]
    private static let cursorTokens = ["{curseur}", "{cursor}"]

    /// Le rendu a-t-il besoin du presse-papiers ? (Sa lecture est asynchrone, et seulement si nécessaire.)
    public static func needsClipboard(_ content: String) -> Bool {
        clipboardTokens.contains { content.contains($0) }
    }

    /// `clipboard` nil : variable remplacée par du vide (presse-papiers vide ou inaccessible).
    /// Seul le premier {curseur} compte ; les suivants sont retirés. Les autres accolades restent telles quelles.
    public static func render(_ content: String, now: Date = Date(), locale: Locale = .current,
                              clipboard: String? = nil) -> RenderedSnippet {
        var text = content
        let date = DateFormatter()
        date.locale = locale
        date.dateStyle = .long
        date.timeStyle = .none
        let time = DateFormatter()
        time.locale = locale
        time.dateStyle = .none
        time.timeStyle = .short

        for token in dateTokens { text = text.replacingOccurrences(of: token, with: date.string(from: now)) }
        for token in timeTokens { text = text.replacingOccurrences(of: token, with: time.string(from: now)) }
        for token in clipboardTokens { text = text.replacingOccurrences(of: token, with: clipboard ?? "") }

        // Premier marqueur de curseur, quel que soit l'alias.
        let first = cursorTokens.compactMap { text.range(of: $0) }.min { $0.lowerBound < $1.lowerBound }
        guard let range = first else { return RenderedSnippet(text: text, cursorOffsetFromEnd: 0) }
        var before = String(text[..<range.lowerBound])
        var tail = String(text[range.upperBound...])
        for alias in cursorTokens {
            before = before.replacingOccurrences(of: alias, with: "")
            tail = tail.replacingOccurrences(of: alias, with: "")
        }
        return RenderedSnippet(text: before + tail, cursorOffsetFromEnd: tail.count)
    }
}

// MARK: - Raccourcis

/// Repère un raccourci tapé juste avant le curseur.
///
/// - Expansion immédiate (dès la dernière lettre) pour un raccourci qui commence par un
///   signe (« ;adr », « /sig ») et qu'aucun autre raccourci ne prolonge.
/// - Sinon, expansion au séparateur (espace, ponctuation, retour) : un raccourci fait de
///   lettres (« adr ») ne se déclenche jamais au milieu d'un mot comme « adresse ».
/// - Un raccourci fait de lettres doit commencer le mot : précédé du début du texte ou d'un
///   caractère qui n'est ni une lettre ni un chiffre. Un raccourci qui commence par un signe
///   se déclenche partout (« abc;adr »), comme dans Raycast.
public struct SnippetMatcher: Sendable {
    /// Raccourcis en minuscules, du plus long au plus court.
    private let shortcuts: [String]

    public init(shortcuts: [String]) {
        self.shortcuts = Set(shortcuts.map { $0.lowercased() }.filter { !$0.isEmpty })
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    }

    public var isEmpty: Bool { shortcuts.isEmpty }

    /// Raccourci (en minuscules) qui termine le texte, précédé d'une frontière de mot. Le plus long.
    public func completedShortcut(before text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let tail = text.suffix(shortcuts.first.map { $0.count + 1 } ?? 0).lowercased()
        for shortcut in shortcuts where tail.hasSuffix(shortcut) {
            let start = tail.index(tail.endIndex, offsetBy: -shortcut.count)
            // Un raccourci qui commence par un signe (« ;adr ») porte son propre déclencheur.
            if let first = shortcut.first, !Self.isWordCharacter(first) { return shortcut }
            // La queue fait un caractère de plus que le plus long raccourci : si le raccourci
            // en occupe le début, c'est qu'il commence le texte.
            if start == tail.startIndex { return shortcut }
            if !Self.isWordCharacter(tail[tail.index(before: start)]) { return shortcut }
        }
        return nil
    }

    /// Raccourci à développer immédiatement, sans attendre de séparateur.
    public func immediateShortcut(before text: String?) -> String? {
        guard let shortcut = completedShortcut(before: text),
              let first = shortcut.first, !Self.isWordCharacter(first),
              !shortcuts.contains(where: { $0 != shortcut && $0.hasPrefix(shortcut) })
        else { return nil }
        return shortcut
    }

    /// Mot en cours (depuis le dernier espace) s'il peut devenir un raccourci : utilisé pour
    /// proposer les snippets dans la barre. Un mot fait de lettres n'est proposé que s'il est
    /// exactement un raccourci (pas de bruit pendant la frappe normale).
    public func partialToken(before text: String?) -> String? {
        guard let text, let last = text.last, !last.isWhitespace else { return nil }
        let token = String(text.reversed().prefix { !$0.isWhitespace }.reversed()).lowercased()
        guard let first = token.first else { return nil }
        if Self.isWordCharacter(first) {
            return shortcuts.contains(token) ? token : nil
        }
        return shortcuts.contains { $0.hasPrefix(token) } ? token : nil
    }

    /// Raccourcis qui commencent par `token`.
    public func shortcuts(withPrefix token: String) -> [String] {
        let token = token.lowercased()
        return shortcuts.filter { $0.hasPrefix(token) }.sorted { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}

// MARK: - Validation et recherche

public enum SnippetValidation {
    /// Message d'erreur pour un raccourci, nil s'il est valable. Un raccourci vide est permis
    /// (snippet accessible seulement depuis le panneau).
    public static func shortcutError(_ shortcut: String, id: String, existing: [Snippet]) -> String? {
        guard !shortcut.isEmpty else { return nil }
        if shortcut.contains(where: \.isWhitespace) { return tr("Pas d'espace dans un raccourci.") }
        if shortcut.count < 2 { return tr("Au moins 2 caractères.") }
        if existing.contains(where: { $0.id != id && $0.shortcut.lowercased() == shortcut.lowercased() }) {
            return tr("Ce raccourci est déjà utilisé.")
        }
        return nil
    }
}

public enum SnippetSearch {
    /// Recherche dans le raccourci, le titre et le contenu (sans accents ni casse).
    /// Ordre : raccourci qui commence par la requête, titre qui commence, titre qui contient,
    /// contenu qui contient ; à égalité, les plus utilisés d'abord.
    public static func search(_ query: String, in snippets: [Snippet]) -> [Snippet] {
        let needle = TextFolding.fold(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return snippets }
        var ranked: [(rank: Int, snippet: Snippet)] = []
        for snippet in snippets {
            let shortcut = TextFolding.fold(snippet.shortcut)
            let title = TextFolding.fold(snippet.displayTitle)
            let rank: Int
            if shortcut.hasPrefix(needle) || shortcut.dropFirst().hasPrefix(needle) { rank = 0 }
            else if title.hasPrefix(needle) { rank = 1 }
            else if title.contains(needle) { rank = 2 }
            else if TextFolding.fold(snippet.content).contains(needle) { rank = 3 }
            else { continue }
            ranked.append((rank, snippet))
        }
        return ranked.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank
                : $0.snippet.uses != $1.snippet.uses ? $0.snippet.uses > $1.snippet.uses
                : $0.snippet.displayTitle.localizedCompare($1.snippet.displayTitle) == .orderedAscending
        }.map(\.snippet)
    }
}
