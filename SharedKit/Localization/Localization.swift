import Foundation

/// Textes affichés : écrits en français dans le code, traduits dans `Localizable.xcstrings`
/// (copié dans l'app, le clavier et SharedKit). Les littéraux passés directement à SwiftUI
/// (`Text("…")`, `Button("…")`) sont traduits sans aide ; `tr` sert partout où il faut un `String`.
public func tr(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: AppLanguage.bundle)
}

/// « Annuler » au sens de défaire (Undo), distinct du bouton « Annuler » (Cancel).
public var undoTitle: String { String(localized: "undo", defaultValue: "Annuler", bundle: AppLanguage.bundle) }

public enum AppLanguage {
    static let bundle = Bundle(for: Token.self)
    private final class Token {}

    /// Langue de l'interface, selon celle de l'iPhone.
    public static let current = bundle.preferredLocalizations.first
        .flatMap { Language(rawValue: String($0.prefix(2))) } ?? .french

    /// Langues de frappe actives tant que l'utilisateur n'a rien choisi.
    public static let typingLanguages = defaultTypingLanguages(interface: current, preferred: Locale.preferredLanguages)

    /// Français et anglais, comme depuis le début ; l'espagnol seulement si l'iPhone l'utilise.
    /// Un iPhone en espagnol part de l'espagnol et de l'anglais.
    static func defaultTypingLanguages(interface: Language, preferred: [String]) -> [Language] {
        let used = Set(preferred.compactMap { Language(rawValue: String($0.prefix(2))) })
        let base: Set<Language> = interface == .spanish ? [.spanish, .english] : [.french, .english]
        let active = base.union(used)
        return [interface] + Language.allCases.filter { $0 != interface && active.contains($0) }
    }
}
