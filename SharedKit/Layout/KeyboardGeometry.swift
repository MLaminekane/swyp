import CoreGraphics

/// Dimensions du clavier selon l'appareil et l'orientation.
public struct KeyMetrics: Sendable, Equatable {
    public var rowHeight: CGFloat
    public var horizontalGap: CGFloat
    public var verticalGap: CGFloat
    public var topBarHeight: CGFloat     // barre de suggestions, sert aussi d'espace aux popups
    public var bottomPadding: CGFloat
    public var cornerRadius: CGFloat
    /// Marge à gauche et à droite des rangées (les touches du bord restent touchables jusqu'au bord).
    public var sideInset: CGFloat = 0

    /// Style iOS 26 et suivants : touches plus grandes et plus arrondies (mesures du clavier Apple).
    public static var usesModernStyle: Bool {
        if #available(iOS 26, *) { true } else { false }
    }

    public static func standard(device: DeviceKind, landscape: Bool, width: CGFloat = 0) -> KeyMetrics {
        usesModernStyle ? modern(device: device, landscape: landscape, width: width) : classic(device: device, landscape: landscape)
    }

    /// En portrait, les grands iPhone disposent de touches plus hautes.
    static func modern(device: DeviceKind, landscape: Bool, width: CGFloat) -> KeyMetrics {
        let scale = min(1, max(0, (width - 375) / 65))
        return switch (device, landscape) {
        case (.phone, false):
            KeyMetrics(rowHeight: 51.5 + 4.5 * scale, horizontalGap: 6.5, verticalGap: 10.5 + scale,
                       topBarHeight: 48, bottomPadding: 6 + 4 * scale, cornerRadius: 8.5, sideInset: 3)
        case (.phone, true):
            KeyMetrics(rowHeight: 40, horizontalGap: 6, verticalGap: 7, topBarHeight: 44, bottomPadding: 2,
                       cornerRadius: 7.5, sideInset: 3)
        case (.pad, false):
            KeyMetrics(rowHeight: 64, horizontalGap: 12, verticalGap: 10, topBarHeight: 50, bottomPadding: 6,
                       cornerRadius: 10, sideInset: 4)
        case (.pad, true):
            KeyMetrics(rowHeight: 84, horizontalGap: 14, verticalGap: 12, topBarHeight: 54, bottomPadding: 8,
                       cornerRadius: 11, sideInset: 4)
        }
    }

    /// iOS 17 et 18.
    static func classic(device: DeviceKind, landscape: Bool) -> KeyMetrics {
        switch (device, landscape) {
        case (.phone, false):
            KeyMetrics(rowHeight: 54, horizontalGap: 6, verticalGap: 11, topBarHeight: 48, bottomPadding: 4, cornerRadius: 5)
        case (.phone, true):
            KeyMetrics(rowHeight: 40, horizontalGap: 6, verticalGap: 7, topBarHeight: 44, bottomPadding: 2, cornerRadius: 5)
        case (.pad, false):
            KeyMetrics(rowHeight: 64, horizontalGap: 12, verticalGap: 10, topBarHeight: 50, bottomPadding: 6, cornerRadius: 7)
        case (.pad, true):
            KeyMetrics(rowHeight: 84, horizontalGap: 14, verticalGap: 12, topBarHeight: 54, bottomPadding: 8, cornerRadius: 8)
        }
    }

    public func totalHeight(rowCount: Int) -> CGFloat {
        totalHeight(rows: CGFloat(rowCount))
    }

    /// `rows` peut être fractionnaire (rangée de chiffres plus basse).
    public func totalHeight(rows: CGFloat) -> CGFloat {
        topBarHeight + rowHeight * rows + bottomPadding
    }
}

/// Une touche placée à l'écran.
public struct PlacedKey: Sendable, Equatable, Identifiable {
    public let spec: KeySpec
    public let row: Int
    /// Zone de toucher : couvre l'espace entre les touches, et va jusqu'aux bords pour celles des extrémités.
    public let touchFrame: CGRect
    /// Rectangle dessiné.
    public let visualFrame: CGRect

    public var id: String { spec.id }
    public var kind: KeyKind { spec.kind }
}

/// Position de toutes les touches pour une taille donnée, et hit-test.
/// Le rendu SwiftUI et la gestion des touchers utilisent la même géométrie,
/// ce qui servira aussi au swipe : centre de chaque lettre connu.
public struct KeyboardGeometry: Sendable, Equatable {
    public let size: CGSize
    public let keys: [PlacedKey]
    public let rowCount: Int
    /// Haut et hauteur de chaque rangée (elles peuvent avoir des hauteurs différentes).
    public let rowFrames: [(top: CGFloat, height: CGFloat)]

    public static func == (lhs: KeyboardGeometry, rhs: KeyboardGeometry) -> Bool {
        lhs.size == rhs.size && lhs.keys == rhs.keys
    }

    public static let empty = KeyboardGeometry(rows: [], size: .zero, metrics: .standard(device: .phone, landscape: false))

    /// `rowWeights` : hauteur relative de chaque rangée (absent = toutes égales).
    public init(rows: [[KeySpec]], size: CGSize, metrics: KeyMetrics, rowWeights: [CGFloat]? = nil) {
        self.size = size
        rowCount = rows.count
        let weights = rowWeights?.count == rows.count ? rowWeights! : Array(repeating: 1, count: rows.count)
        let totalWeight = max(weights.reduce(0, +), 0.0001)
        var top: CGFloat = 0
        rowFrames = weights.map { weight in
            let height = size.height * weight / totalWeight
            defer { top += height }
            return (top, height)
        }
        guard !rows.isEmpty, size.width > 0, size.height > 0 else {
            keys = []
            return
        }

        let fixedSums = rows.map { row in row.reduce(0.0) { $0 + ($1.width.fixedUnits ?? 0) } }
        // Capacité d'une rangée = la plus large des rangées sans touche flexible.
        let capacity = zip(rows, fixedSums)
            .filter { row, _ in !row.contains { $0.width == .flexible } }
            .map(\.1)
            .max() ?? fixedSums.max() ?? 1
        let unit = (size.width - 2 * metrics.sideInset) / CGFloat(capacity)

        var placed: [PlacedKey] = []
        for (rowIndex, row) in rows.enumerated() {
            let flexibleCount = row.filter { $0.width == .flexible }.count
            let flexibleUnits = flexibleCount > 0 ? max(0, capacity - fixedSums[rowIndex]) / Double(flexibleCount) : 0
            let widths = row.map { CGFloat($0.width.fixedUnits ?? flexibleUnits) * unit }
            var x = (size.width - widths.reduce(0, +)) / 2   // rangée centrée
            let (y, rowHeight) = rowFrames[rowIndex]

            for (column, spec) in row.enumerated() {
                let cell = CGRect(x: x, y: y, width: widths[column], height: rowHeight)
                var touch = cell
                if column == 0 {
                    touch.size.width += touch.minX
                    touch.origin.x = 0
                }
                if column == row.count - 1 {
                    touch.size.width = size.width - touch.minX
                }
                var visual = cell.insetBy(dx: metrics.horizontalGap / 2, dy: metrics.verticalGap / 2)
                // Garder les zones tactiles entières et dégager les lettres près de Maj et ⌫.
                if KeyMetrics.usesModernStyle, row.first?.kind == .shift, row.last?.kind == .delete,
                   spec.kind == .shift || spec.kind == .delete {
                    let inset = unit * 0.2
                    visual.size.width -= inset
                    if spec.kind == .delete { visual.origin.x += inset }
                }
                placed.append(PlacedKey(spec: spec, row: rowIndex, touchFrame: touch, visualFrame: visual))
                x += widths[column]
            }
        }
        keys = placed
    }

    /// Distance entre les centres de deux lettres voisines (unité du swipe).
    public var keyPitch: CGFloat {
        let firstRow = keys.filter { $0.row == 0 }
        guard firstRow.count >= 2 else { return max(size.width / 10, 1) }
        return firstRow[1].visualFrame.midX - firstRow[0].visualFrame.midX
    }

    /// Touche sous un point. Tout point de la zone des touches renvoie une touche :
    /// les espaces entre les touches et les marges appartiennent à la plus proche.
    public func hitTest(_ point: CGPoint) -> PlacedKey? {
        guard rowCount > 0, !keys.isEmpty, point.x.isFinite, point.y.isFinite else { return nil }
        let row = rowFrames.lastIndex { point.y >= $0.top } ?? 0
        let candidates = keys.lazy.filter { $0.row == row }
        if let hit = candidates.first(where: { point.x >= $0.touchFrame.minX && point.x < $0.touchFrame.maxX }) {
            return hit
        }
        return candidates.min { abs($0.touchFrame.midX - point.x) < abs($1.touchFrame.midX - point.x) }
    }
}
