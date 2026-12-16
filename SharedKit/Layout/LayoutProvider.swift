import Foundation
import CoreGraphics

/// Construit les rangées de touches pour une disposition, une page et un appareil.
public enum LayoutProvider {
    private typealias Item = (kind: KeyKind, width: KeyWidth)

    public static func rows(
        layout: KeyboardLayoutType,
        mode: KeyboardMode,
        device: DeviceKind,
        showsGlobeKey: Bool,
        showsEmojiKey: Bool = true,
        numberRow: Bool = false,
        periodKey: Bool = false
    ) -> [[KeySpec]] {
        let content = characterRows(layout: layout, mode: mode)
        var items: [[Item]] = switch device {
        case .phone: phoneRows(content: content, mode: mode, globe: showsGlobeKey, emoji: showsEmojiKey,
                               period: periodKey && mode == .letters)
        case .pad: padRows(content: content, mode: mode, globe: showsGlobeKey)
        }
        // Rangée de chiffres : seulement sur la page des lettres (la page 123 commence déjà par 1–0).
        if hasNumberRow(numberRow, mode: mode) { items.insert(letterKeys(chars("1234567890")), at: 0) }
        // L'identifiant « rangée-colonne » reste stable quand on bascule Maj.
        return items.enumerated().map { rowIndex, row in
            row.enumerated().map { column, item in
                KeySpec(id: "\(rowIndex)-\(column)", kind: item.kind, width: item.width)
            }
        }
    }

    /// Hauteur de la rangée de chiffres, en rangées normales : plus basse, comme sur Gboard.
    public static let numberRowWeight: CGFloat = 0.8

    public static func hasNumberRow(_ enabled: Bool, mode: KeyboardMode) -> Bool {
        enabled && mode == .letters
    }

    /// Hauteur relative de chaque rangée. Avec la rangée de chiffres activée, la hauteur totale
    /// reste la même sur toutes les pages (4,8 rangées) : les pages 123 / #+= ont des touches
    /// un peu plus hautes, et le clavier ne change pas de taille en basculant.
    public static func rowWeights(rowCount: Int, numberRow: Bool, mode: KeyboardMode) -> [CGFloat] {
        if hasNumberRow(numberRow, mode: mode) {
            return [numberRowWeight] + Array(repeating: 1, count: max(0, rowCount - 1))
        }
        return Array(repeating: 1, count: rowCount)
    }

    /// Hauteur totale des touches, en rangées normales.
    public static func heightInRows(numberRow: Bool) -> CGFloat {
        4 + (numberRow ? numberRowWeight : 0)
    }

    /// Les 3 rangées de caractères de chaque page (en minuscules).
    static func characterRows(layout: KeyboardLayoutType, mode: KeyboardMode) -> [[String]] {
        switch mode {
        case .letters:
            switch layout {
            case .azerty: [chars("azertyuiop"), chars("qsdfghjklm"), chars("wxcvbn'")]
            case .qwerty: [chars("qwertyuiop"), chars("asdfghjkl"), chars("zxcvbnm")]
            case .qwertz: [chars("qwertzuiopü"), chars("asdfghjklöä"), chars("yxcvbnm")]
            case .spanish: [chars("qwertyuiop"), chars("asdfghjklñ"), chars("zxcvbnm")]
            }
        case .numbers:
            [chars("1234567890"),
             ["-", "/", ":", ";", "(", ")", "€", "&", "@", "\""],
             layout == .spanish ? [".", ",", "¿", "?", "¡", "!", "'"] : [".", ",", "?", "!", "'"]]
        case .symbols:
            [["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
             ["_", "\\", "|", "~", "<", ">", "$", "£", "¥", "•"],
             [".", ",", "?", "!", "'"]]
        }
    }

    private static func chars(_ string: String) -> [String] { string.map(String.init) }

    /// Touche de gauche de la 3e rangée : Maj en lettres, bascule de page sinon.
    private static func row3Modifier(for mode: KeyboardMode) -> KeyKind {
        switch mode {
        case .letters: .shift
        case .numbers: .modeSwitch(.symbols)
        case .symbols: .modeSwitch(.numbers)
        }
    }

    /// Touche « 123 » / « ABC » de la rangée du bas.
    private static func bottomModeKey(for mode: KeyboardMode) -> KeyKind {
        mode == .letters ? .modeSwitch(.numbers) : .modeSwitch(.letters)
    }

    private static func letterKeys(_ row: [String], width: Double = 1) -> [Item] {
        row.map { (.character($0), .units(width)) }
    }

    // MARK: iPhone

    private static func phoneRows(content: [[String]], mode: KeyboardMode, globe: Bool, emoji: Bool,
                                  period: Bool = false) -> [[Item]] {
        let capacity = Double(max(content[0].count, content[1].count))
        // Les touches de la 3e rangée s'élargissent quand il y en a peu (ponctuation).
        let row3Width = min(mode == .letters ? 1.15 : 1.4, (capacity - 3) / Double(content[2].count))

        var row3: [Item] = [(row3Modifier(for: mode), .units(1.5))]
        row3 += letterKeys(content[2], width: row3Width)
        row3.append((.delete, .units(1.5)))

        var row4: [Item] = [(bottomModeKey(for: mode), .units(1.25))]
        if globe {
            row4.append((.globe, .units(1.25)))
        } else if emoji && KeyMetrics.usesModernStyle {
            row4.append((.emoji, .units(1.25)))
        }
        row4.append((.space, .flexible))
        if period {
            // « . » à droite de l'espace ; appui long : , ? ! … ' : ;  (retour un peu plus étroit).
            row4.append((.character("."), .units(1.25)))
            row4.append((.returnKey, .units(2)))
        } else {
            row4.append((.returnKey, .units(2.5)))
        }

        return [letterKeys(content[0]), letterKeys(content[1]), row3, row4]
    }

    // MARK: iPad

    private static func padRows(content: [[String]], mode: KeyboardMode, globe: Bool) -> [[Item]] {
        let row1 = letterKeys(content[0]) + [(.delete, .units(1.5))]
        let row2 = letterKeys(content[1]) + [(.returnKey, .units(1.75))]
        let capacity = max(Double(content[0].count) + 1.5, Double(content[1].count) + 1.75)

        let middle = mode == .letters ? content[2] + [",", "."] : content[2]
        let middleWidth = min(mode == .letters ? 1 : 2, (capacity - 2.5) / Double(middle.count))
        let modifier = row3Modifier(for: mode)
        let row3: [Item] = [(modifier, .units(1.25))] + letterKeys(middle, width: middleWidth) + [(modifier, .units(1.25))]

        var row4: [Item] = [(bottomModeKey(for: mode), .units(1.5))]
        if globe { row4.append((.globe, .units(1))) }
        row4.append((.space, .flexible))
        row4.append((bottomModeKey(for: mode), .units(1.5)))
        row4.append((.dismiss, .units(1.25)))

        return [row1, row2, row3, row4]
    }
}
