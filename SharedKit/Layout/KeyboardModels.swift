import Foundation

/// Disposition des lettres choisie par l'utilisateur.
public enum KeyboardLayoutType: String, CaseIterable, Codable, Sendable, Identifiable {
    case azerty, qwerty, qwertz
    /// QWERTY avec la touche « ñ ».
    case spanish = "qwerty-es"

    public var id: String { rawValue }
    public var displayName: String { self == .spanish ? "QWERTY Ñ" : rawValue.uppercased() }

    /// Disposition par défaut d'une langue.
    public static func standard(for language: Language) -> KeyboardLayoutType {
        switch language {
        case .french: .azerty
        case .english: .qwerty
        case .spanish: .spanish
        }
    }
}

/// Page affichée par le clavier.
public enum KeyboardMode: Sendable, Hashable {
    case letters   // lettres
    case numbers   // chiffres et ponctuation (page 1)
    case symbols   // symboles (page 2)
}

/// État de la touche Majuscule.
public enum ShiftState: Sendable, Hashable {
    case off
    case on        // une seule lettre en majuscule
    case capsLock  // verrouillage (double tap)

    public var isActive: Bool { self != .off }
}

/// Famille d'appareil : la disposition change entre iPhone et iPad.
public enum DeviceKind: Sendable, Hashable {
    case phone, pad
}

/// Ce que fait une touche.
public enum KeyKind: Sendable, Hashable {
    case character(String)
    case shift
    case delete
    case space
    case returnKey
    case modeSwitch(KeyboardMode)
    case globe      // changement de clavier (🌐)
    case emoji      // panneau emoji de Swyp
    case dismiss    // masquer le clavier (iPad)

    public var isCharacter: Bool {
        if case .character = self { true } else { false }
    }
}

/// Largeur d'une touche, en « unités » (1 unité = une lettre standard).
public enum KeyWidth: Sendable, Hashable {
    case units(Double)
    case flexible   // se partage la place restante (barre d'espace)

    var fixedUnits: Double? {
        if case .units(let value) = self { value } else { nil }
    }
}

/// Description d'une touche dans une rangée, indépendante de la taille de l'écran.
public struct KeySpec: Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: KeyKind
    public let width: KeyWidth

    public init(id: String, kind: KeyKind, width: KeyWidth) {
        self.id = id
        self.kind = kind
        self.width = width
    }
}
