import SwiftUI

public enum HandPosition: String, CaseIterable, Sendable {
    case left, center, right
    public var title: String {
        switch self {
        case .left: tr("Gauche")
        case .center: tr("Centré")
        case .right: tr("Droite")
        }
    }

    public func inset(width: CGFloat) -> CGFloat {
        self == .center ? 0 : max(0, min(width - 276, (width * 0.17).rounded()))
    }
}

public enum KeyboardTool: String, CaseIterable, Sendable {
    case clipboard, emoji, snippets, ai, code, gif

    public var title: String {
        switch self {
        case .clipboard: tr("Presse-papiers")
        case .emoji: tr("Emojis")
        case .snippets: tr("Snippets")
        case .ai: tr("Actions IA")
        case .code: tr("Mode développeur")
        case .gif: "GIF"
        }
    }

    public var symbol: String {
        switch self {
        case .clipboard: "doc.on.clipboard"
        case .emoji: "face.smiling"
        case .snippets: "text.quote"
        case .ai: "sparkles"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .gif: "photo.on.rectangle"
        }
    }

    public static func ordered(_ ids: [String]) -> [Self] {
        var seen = Set<Self>()
        return (ids.compactMap(Self.init(rawValue:)) + allCases).filter { seen.insert($0).inserted }
    }
}

public enum KeyboardPalette: String, CaseIterable, Sendable {
    case system, iris, ocean, mint, rose, graphite
    public var title: String {
        switch self {
        case .system: tr("Système")
        case .iris: tr("Iris")
        case .ocean: tr("Océan")
        case .mint: tr("Menthe")
        case .rose: tr("Rose")
        case .graphite: tr("Graphite")
        }
    }
    public var color: Color {
        switch self {
        case .system: .blue
        case .iris: Color(red: 0.40, green: 0.26, blue: 0.88)
        case .ocean: Color(red: 0, green: 0.38, blue: 0.75)
        case .mint: Color(red: 0, green: 0.46, blue: 0.38)
        case .rose: Color(red: 0.77, green: 0.17, blue: 0.38)
        case .graphite: Color(white: 0.31)
        }
    }

    public func theme(dark: Bool, reduceTransparency: Bool, intensity: Double) -> KeyboardTheme {
        var theme = KeyboardTheme.system(dark: dark, reduceTransparency: reduceTransparency)
        guard self != .system else { return theme }
        let strength = min(1, max(0, intensity))
        let rgb = color.resolve(in: EnvironmentValues())
        func shade(_ white: Double, _ amount: Double) -> Color {
            func channel(_ component: Float) -> Double { Double(component) * (1 - amount) + white * amount }
            return Color(red: channel(rgb.red), green: channel(rgb.green), blue: channel(rgb.blue))
        }
        let base = dark ? shade(0, 0.72) : shade(1, 0.78)
        theme.background = base.opacity(reduceTransparency ? 1 : 0.25 + 0.75 * strength)
        theme.key = dark ? shade(0, 0.42 - strength * 0.28) : shade(1, 1 - strength * 0.12)
        theme.keyPressed = shade(1, dark ? 0.22 : 0.65)
        theme.specialKey = theme.key
        theme.specialKeyPressed = theme.keyPressed
        theme.primaryKey = dark ? shade(1, 0.14) : color
        theme.selection = theme.primaryKey
        theme.popup = theme.key
        return theme
    }
}

/// iOS dessine le contour et la zone du globe en dehors de l’extension.
/// La teinte reste sous les touches et se fond dans le matériau système aux deux extrémités.
public struct KeyboardBackdrop: View {
    let color: Color
    let headerHeight: CGFloat

    public init(theme: KeyboardTheme, headerHeight: CGFloat) {
        color = theme.background
        self.headerHeight = headerHeight
    }

    public var body: some View {
        if !KeyMetrics.usesModernStyle {
            color
        } else {
            GeometryReader { proxy in
                let top = min(0.28, headerHeight / max(1, proxy.size.height))
                LinearGradient(stops: [
                    .init(color: color.opacity(0), location: 0),
                    .init(color: color.opacity(0), location: top * 0.75),
                    .init(color: color, location: top * 1.55),
                    .init(color: color, location: 0.76),
                    .init(color: color.opacity(0), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}
