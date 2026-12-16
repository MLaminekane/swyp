import Foundation
import os

/// Textes affichés : écrits en français dans le code, traduits dans `Localizable.xcstrings`
/// (copié dans l'app, le clavier et SharedKit). Les littéraux passés directement à SwiftUI
/// (`Text("…")`, `Button("…")`) sont traduits sans aide ; `tr` sert partout où il faut un `String`.
public func tr(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: AppLanguage.texts)
}

/// « Annuler » au sens de défaire (Undo), distinct du bouton « Annuler » (Cancel).
public var undoTitle: String { String(localized: "undo", defaultValue: "Annuler", bundle: AppLanguage.texts) }

public enum AppLanguage {
    static let bundle = Bundle(for: Token.self)
    private final class Token {}

    private struct Menus {
        var choice: Language?
        var bundle: Bundle?
    }
    private static let menus = OSAllocatedUnfairLock(uncheckedState: Menus())

    /// Réglage « Langue des menus » ; nil : la langue de l'iPhone.
    /// Sans effet sur la frappe, dont les langues se règlent à part.
    public static func setMenus(_ choice: Language?) {
        menus.withLockUnchecked {
            guard $0.choice != choice else { return }
            let path = choice.flatMap { bundle.path(forResource: $0.rawValue, ofType: "lproj") }
            $0 = Menus(choice: choice, bundle: path.flatMap(Bundle.init(path:)))
        }
    }

    /// Langue affichée dans les menus.
    public static var menuLanguage: Language { menus.withLockUnchecked { $0.choice } ?? current }

    /// Textes lus par `tr`.
    static var texts: Bundle { menus.withLockUnchecked { $0.bundle } ?? bundle }

    /// À placer dans l'environnement SwiftUI, pour les littéraux (`Text("…")`) et les dates.
    /// La région de l'iPhone est gardée.
    public static func locale(for choice: Language?) -> Locale {
        guard let choice else { return .current }
        return Locale(identifier: choice.rawValue + (Locale.current.region.map { "_" + $0.identifier } ?? ""))
    }

    /// Langue de l'iPhone parmi celles de Swyp. Sert aux choix par défaut de la frappe.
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
