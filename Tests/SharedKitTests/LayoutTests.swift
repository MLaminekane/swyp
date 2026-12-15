import Testing
import CoreGraphics
@testable import SharedKit

struct LayoutTests {
    private func letters(in rows: [[KeySpec]]) -> [String] {
        rows.flatMap { $0 }.compactMap { spec in
            if case .character(let c) = spec.kind { c } else { nil }
        }
    }

    @Test(arguments: KeyboardLayoutType.allCases, [DeviceKind.phone, .pad])
    func toutesLesLettresSontPresentes(layout: KeyboardLayoutType, device: DeviceKind) {
        let rows = LayoutProvider.rows(layout: layout, mode: .letters, device: device, showsGlobeKey: true)
        #expect(rows.count == 4)
        let present = Set(letters(in: rows))
        for scalar in "abcdefghijklmnopqrstuvwxyz" {
            #expect(present.contains(String(scalar)), "\(scalar) manque en \(layout)")
        }
    }

    @Test func premiereRangeeAzerty() {
        let rows = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false)
        #expect(letters(in: [rows[0]]).joined() == "azertyuiop")
    }

    @Test func toucheGlobeSeulementSiNecessaire() {
        let with = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: true)
        let without = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false)
        #expect(with.flatMap { $0 }.contains { $0.kind == .globe })
        #expect(!without.flatMap { $0 }.contains { $0.kind == .globe })
    }

    @Test func identifiantsUniques() {
        for mode in [KeyboardMode.letters, .numbers, .symbols] {
            let rows = LayoutProvider.rows(layout: .qwertz, mode: mode, device: .pad, showsGlobeKey: true)
            let ids = rows.flatMap { $0 }.map(\.id)
            #expect(Set(ids).count == ids.count)
        }
    }

    @Test func raccourciEmojiSansRemplacerLeGlobe() {
        guard KeyMetrics.usesModernStyle else { return }
        for mode in [KeyboardMode.letters, .numbers, .symbols] {
            for globe in [true, false] {
                let rows = LayoutProvider.rows(layout: .qwerty, mode: mode, device: .phone, showsGlobeKey: globe)
                let expected: KeyKind = globe ? .globe : .emoji
                #expect(rows[3].map(\.kind).dropFirst() == [expected, .space, .returnKey])
                let hidden = LayoutProvider.rows(layout: .qwerty, mode: mode, device: .phone,
                                                 showsGlobeKey: globe, showsEmojiKey: false)
                let remaining: [KeyKind] = globe ? [.globe, .space, .returnKey] : [.space, .returnKey]
                #expect(Array(hidden[3].map(\.kind).dropFirst()) == remaining)
            }
        }
    }
}

struct GeometryTests {
    private let size = CGSize(width: 390, height: 216)
    private let metrics = KeyMetrics.standard(device: .phone, landscape: false)

    @Test(arguments: KeyboardLayoutType.allCases)
    func espaceRecupereLaZoneEmoji(layout: KeyboardLayoutType) throws {
        guard KeyMetrics.usesModernStyle else { return }
        func keyboard(show: Bool) -> KeyboardGeometry {
            let rows = LayoutProvider.rows(layout: layout, mode: .letters, device: .phone,
                                           showsGlobeKey: false, showsEmojiKey: show)
            return KeyboardGeometry(rows: rows, size: size, metrics: metrics)
        }
        let visible = keyboard(show: true)
        let hidden = keyboard(show: false)
        let emoji = try #require(visible.keys.first { $0.kind == .emoji }).touchFrame
        let initial = try #require(visible.keys.first { $0.kind == .space }).touchFrame
        let expanded = try #require(hidden.keys.first { $0.kind == .space }).touchFrame
        #expect(abs(expanded.width - initial.width - emoji.width) < 0.01)
        #expect(hidden.hitTest(CGPoint(x: emoji.midX, y: emoji.midY))?.kind == .space)
    }

    private func geometry(_ layout: KeyboardLayoutType) -> KeyboardGeometry {
        let rows = LayoutProvider.rows(layout: layout, mode: .letters, device: .phone, showsGlobeKey: true)
        return KeyboardGeometry(rows: rows, size: size, metrics: metrics)
    }

    @Test(arguments: KeyboardLayoutType.allCases)
    func lesZonesTactilesCouvrentChaqueRangee(layout: KeyboardLayoutType) {
        let geometry = geometry(layout)
        for row in 0..<geometry.rowCount {
            let keys = geometry.keys.filter { $0.row == row }.sorted { $0.touchFrame.minX < $1.touchFrame.minX }
            #expect(abs(keys.first!.touchFrame.minX) < 0.01)
            #expect(abs(keys.last!.touchFrame.maxX - size.width) < 0.01)
            for (left, right) in zip(keys, keys.dropFirst()) {
                #expect(abs(left.touchFrame.maxX - right.touchFrame.minX) < 0.01, "trou entre deux touches")
            }
        }
    }

    @Test func toutPointRenvoieUneTouche() {
        let geometry = geometry(.azerty)
        for x in stride(from: 0.0, to: size.width, by: 7) {
            for y in stride(from: 0.0, to: size.height, by: 7) {
                #expect(geometry.hitTest(CGPoint(x: x, y: y)) != nil)
            }
        }
    }

    @Test func leBordGaucheDeLaRangeeDecaleeVisantA() {
        // En QWERTY, la 2e rangée est décalée : le bord gauche doit quand même donner « a ».
        let geometry = geometry(.qwerty)
        let rowHeight = size.height / 4
        let key = geometry.hitTest(CGPoint(x: 1, y: rowHeight * 1.5))
        #expect(key?.kind == .character("a"))
    }

    @Test func espaceEntreDeuxTouchesAttribue() {
        let geometry = geometry(.azerty)
        let a = geometry.keys.first { $0.kind == .character("a") }!
        let z = geometry.keys.first { $0.kind == .character("z") }!
        let gapPoint = CGPoint(x: (a.visualFrame.maxX + z.visualFrame.minX) / 2, y: a.visualFrame.midY)
        let hit = geometry.hitTest(gapPoint)
        #expect(hit?.id == a.id || hit?.id == z.id)
    }

    @Test(arguments: [320.0, 375.0, 402.0, 440.0])
    func touchesPortraitEtZonesTactiles(width: CGFloat) throws {
        guard KeyMetrics.usesModernStyle else { return }
        let metrics = KeyMetrics.standard(device: .phone, landscape: false, width: width)
        let rows = LayoutProvider.rows(layout: .qwerty, mode: .letters, device: .phone, showsGlobeKey: false)
        let size = CGSize(width: width, height: metrics.rowHeight * 4)
        let layout = KeyboardGeometry(rows: rows, size: size, metrics: metrics)
        for key in layout.keys {
            let frame = key.visualFrame
            #expect(frame.height >= 41)
            #expect(key.touchFrame.contains(frame))
            #expect(layout.hitTest(CGPoint(x: frame.midX, y: frame.midY))?.kind == key.kind)
        }
        let space = try #require(layout.keys.first { $0.kind == .space })
        #expect(space.visualFrame.width > width * 0.45)
        let shift = try #require(layout.keys.first { $0.kind == .shift })
        let delete = try #require(layout.keys.first { $0.kind == .delete })
        #expect(abs(shift.visualFrame.width - delete.visualFrame.width) < 0.01)
    }
}

struct AccentMapTests {
    @Test func accentsDuE() {
        let variants = AccentMap.variants(for: "e", uppercase: false)
        #expect(variants.first == "é")
        #expect(variants.contains("è"))
    }

    @Test func accentsEnMajuscules() {
        #expect(AccentMap.variants(for: "e", uppercase: true).first == "É")
        #expect(AccentMap.variants(for: "c", uppercase: true).first == "Ç")
    }

    @Test func pasDAccentPourX() {
        #expect(AccentMap.variants(for: "x", uppercase: false).isEmpty)
    }
}

/// Rangée de chiffres (option).
struct NumberRowTests {
    @Test func seulementSurLaPageDesLettres() {
        let letters = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false, numberRow: true)
        #expect(letters.count == 5)
        #expect(letters[0].map(\.kind) == "1234567890".map { .character(String($0)) })
        let numbers = LayoutProvider.rows(layout: .azerty, mode: .numbers, device: .phone, showsGlobeKey: false, numberRow: true)
        #expect(numbers.count == 4)
        let off = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false)
        #expect(off.count == 4)
    }

    @Test func rangeePlusBasseEtHauteurConstante() {
        let metrics = KeyMetrics.standard(device: .phone, landscape: false, width: 440)
        let rows = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false, numberRow: true)
        let height = metrics.rowHeight * LayoutProvider.heightInRows(numberRow: true)
        let weights = LayoutProvider.rowWeights(rowCount: rows.count, numberRow: true, mode: .letters)
        let geometry = KeyboardGeometry(rows: rows, size: CGSize(width: 440, height: height), metrics: metrics, rowWeights: weights)
        #expect(abs(geometry.rowFrames[0].height - metrics.rowHeight * 0.8) < 0.01)
        #expect(abs(geometry.rowFrames[1].height - metrics.rowHeight) < 0.01)
        // Toucher dans la rangée des lettres juste sous les chiffres : « a ».
        let hit = geometry.hitTest(CGPoint(x: 20, y: geometry.rowFrames[1].top + 2))
        #expect(hit?.kind == .character("a"))
        #expect(geometry.hitTest(CGPoint(x: 20, y: 1))?.kind == .character("1"))
    }
}

/// Touche « . » à droite de l'espace (option).
struct PeriodKeyTests {
    @Test func pointAvantRetourSurLesLettres() {
        let rows = LayoutProvider.rows(layout: .azerty, mode: .letters, device: .phone, showsGlobeKey: false, periodKey: true)
        let bottom = rows[3].map(\.kind)
        #expect(bottom.suffix(3) == [.space, .character("."), .returnKey])
        let numbers = LayoutProvider.rows(layout: .azerty, mode: .numbers, device: .phone, showsGlobeKey: false, periodKey: true)
        #expect(!numbers[3].contains { $0.kind == .character(".") })
        #expect(AccentMap.variants(for: ".", uppercase: true).first == ",")
    }
}
