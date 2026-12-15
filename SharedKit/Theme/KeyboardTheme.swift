import SwiftUI

/// Couleurs du clavier : thèmes système clair et sombre, style iOS 26+ ou classique.
public struct KeyboardTheme: Sendable {
    public var background: Color
    public var key: Color
    public var keyPressed: Color
    public var specialKey: Color
    public var specialKeyPressed: Color
    /// Les aperçus et les menus recouvrent du texte et doivent rester opaques.
    public var popup: Color
    public var primaryKey: Color
    public var foreground: Color
    public var primaryForeground: Color
    public var secondaryText: Color
    public var shadow: Color
    public var selection: Color

    /// Style d'iOS 26+ (toutes les touches de la même couleur, fond dessiné par le système)
    /// ou style classique d'iOS 17-18.
    public static func system(dark: Bool, reduceTransparency: Bool = false) -> KeyboardTheme {
        guard KeyMetrics.usesModernStyle else { return dark ? .dark : .light }
        var theme = dark ? modernDark : modernLight
        guard !reduceTransparency else { return theme }

        // iOS fournit déjà le fond teinté et flouté derrière toute l'extension.
        // Garder une très faible opacité dans les espaces tactiles entre les touches.
        theme.background = theme.background.opacity(0.02)
        theme.key = Color.white.opacity(dark ? 0.17 : 0.94)
        theme.keyPressed = dark ? .white.opacity(0.33) : .black.opacity(0.1)
        theme.specialKey = theme.key
        theme.specialKeyPressed = theme.keyPressed
        return theme
    }

    /// Palettes opaques pour « Réduire la transparence ».
    public static let modernDark = KeyboardTheme(
        background: Color(.sRGB, white: 33 / 255),
        key: Color(.sRGB, white: 72 / 255),
        keyPressed: Color(.sRGB, white: 105 / 255),
        specialKey: Color(.sRGB, white: 72 / 255),
        specialKeyPressed: Color(.sRGB, white: 105 / 255),
        popup: Color(.sRGB, white: 72 / 255),
        primaryKey: Color(red: 0.04, green: 0.52, blue: 1.0),
        foreground: .white,
        primaryForeground: .white,
        secondaryText: Color.white.opacity(0.55),
        shadow: .clear,
        selection: Color(red: 0.04, green: 0.52, blue: 1.0)
    )

    public static let modernLight = KeyboardTheme(
        background: Color(red: 0.82, green: 0.83, blue: 0.85),
        key: .white,
        keyPressed: Color(.sRGB, white: 0.80),
        specialKey: .white,
        specialKeyPressed: Color(.sRGB, white: 0.80),
        popup: .white,
        primaryKey: Color(red: 0.0, green: 0.48, blue: 1.0),
        foreground: .black,
        primaryForeground: .white,
        secondaryText: Color.black.opacity(0.62),
        shadow: .clear,
        selection: Color(red: 0.0, green: 0.48, blue: 1.0)
    )

    public static let light = KeyboardTheme(
        background: Color(red: 0.82, green: 0.83, blue: 0.85),
        key: .white,
        keyPressed: Color(red: 0.67, green: 0.69, blue: 0.74),
        specialKey: Color(red: 0.67, green: 0.69, blue: 0.74),
        specialKeyPressed: .white,
        popup: .white,
        primaryKey: Color(red: 0.0, green: 0.48, blue: 1.0),
        foreground: .black,
        primaryForeground: .white,
        secondaryText: Color.black.opacity(0.5),
        shadow: Color(red: 0.53, green: 0.54, blue: 0.56),
        selection: Color(red: 0.0, green: 0.48, blue: 1.0)
    )

    public static let dark = KeyboardTheme(
        background: Color(white: 0.17),
        key: Color(white: 0.42),
        keyPressed: Color(white: 0.28),
        specialKey: Color(white: 0.28),
        specialKeyPressed: Color(white: 0.42),
        popup: Color(white: 0.42),
        primaryKey: Color(red: 0.04, green: 0.52, blue: 1.0),
        foreground: .white,
        primaryForeground: .white,
        secondaryText: Color.white.opacity(0.55),
        shadow: Color.black.opacity(0.4),
        selection: Color(red: 0.04, green: 0.52, blue: 1.0)
    )
}
