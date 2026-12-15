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

    /// L'interface est en français (sinon en anglais), selon la langue de l'iPhone.
    public static let isFrench = bundle.preferredLocalizations.first?.hasPrefix("fr") ?? true

    /// Langue de frappe à l'ouverture du clavier, avant toute détection.
    public static var typing: Language { isFrench ? .french : .english }
}
