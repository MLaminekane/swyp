import Foundation

/// Petite ligne de texte éditable gérée par le clavier lui-même (demande à l'IA…) :
/// le texte, un curseur et une sélection. Les positions comptent des caractères
/// (graphèmes : « é », « 👍🏽 » = 1), comme `adjustTextPosition`.
public struct EditableLine: Equatable, Sendable {
    public private(set) var text: String
    /// Sélection ; vide = simple curseur à `selection.lowerBound`.
    public private(set) var selection: Range<Int>

    public init(_ text: String = "") {
        self.text = text
        selection = text.count..<text.count
    }

    public var count: Int { text.count }
    public var isEmpty: Bool { text.isEmpty }
    public var caret: Int { selection.upperBound }
    public var hasSelection: Bool { !selection.isEmpty }
    public var selectedText: String { String(text[index(selection.lowerBound)..<index(selection.upperBound)]) }

    // MARK: Édition

    /// Remplace la sélection (ou insère au curseur) ; le curseur se place après le texte inséré.
    public mutating func insert(_ string: String) {
        let head = String(text[..<index(selection.lowerBound)]) + string
        text = head + text[index(selection.upperBound)...]
        // Recompté : un accent combinant peut fusionner avec la lettre d'avant.
        setCaret(head.count)
    }

    /// Efface la sélection, sinon le caractère avant le curseur.
    public mutating func deleteBackward() {
        if hasSelection {
            insert("")
        } else if caret > 0 {
            selection = (caret - 1)..<caret
            insert("")
        }
    }

    // MARK: Curseur et sélection

    public mutating func setCaret(_ offset: Int) {
        let clamped = min(max(offset, 0), count)
        selection = clamped..<clamped
    }

    /// Sélection entre deux positions, dans n'importe quel ordre.
    public mutating func select(from anchor: Int, to offset: Int) {
        let a = min(max(anchor, 0), count), b = min(max(offset, 0), count)
        selection = min(a, b)..<max(a, b)
    }

    public mutating func selectAll() { selection = 0..<count }

    public mutating func selectWord(at offset: Int) { selection = wordRange(at: offset) }

    /// Flèches : une sélection se replie d'abord du côté du déplacement.
    public mutating func moveCaret(by characters: Int) {
        guard characters != 0 else { return }
        if hasSelection {
            let edge = characters < 0 ? selection.lowerBound : selection.upperBound
            setCaret(edge + characters - characters.signum())
        } else {
            setCaret(caret + characters)
        }
    }

    /// Saut de mot : début du mot précédent (vers la gauche) ou fin du mot suivant (vers la droite).
    public mutating func moveCaret(words: Int) {
        let ranges = wordRanges()
        var position = words < 0 ? selection.lowerBound : selection.upperBound
        for _ in 0..<abs(words) {
            if words < 0 {
                position = ranges.last(where: { $0.lowerBound < position })?.lowerBound ?? 0
            } else {
                position = ranges.first(where: { $0.upperBound > position })?.upperBound ?? count
            }
        }
        setCaret(position)
    }

    /// Mot qui contient (ou touche) `offset` ; entre deux mots, le plus proche.
    public func wordRange(at offset: Int) -> Range<Int> {
        let ranges = wordRanges()
        if let hit = ranges.first(where: { $0.contains(offset) })
            ?? ranges.first(where: { $0.upperBound == offset }) {
            return hit
        }
        let nearest = ranges.min { distance($0, offset) < distance($1, offset) }
        return nearest ?? (min(offset, count)..<min(offset, count))
    }

    // MARK: Conversions

    /// Position en UTF-16 (pour UIKit / CoreText).
    public func utf16Offset(of offset: Int) -> Int {
        text[..<index(offset)].utf16.count
    }

    /// Position en caractères depuis une position UTF-16 (ramenée au début du caractère qui la contient).
    public func characterOffset(utf16 position: Int) -> Int {
        let utf16 = text.utf16
        let clamped = min(max(position, 0), utf16.count)
        let target = utf16.index(utf16.startIndex, offsetBy: clamped)
        // Au milieu d'un emoji composé : début du caractère.
        let start = target.samePosition(in: text) ?? text.rangeOfComposedCharacterSequence(at: target).lowerBound
        return text.distance(from: text.startIndex, to: start)
    }

    private func index(_ offset: Int) -> String.Index {
        text.index(text.startIndex, offsetBy: min(max(offset, 0), count))
    }

    private func wordRanges() -> [Range<Int>] {
        var result: [Range<Int>] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            let lower = text.distance(from: text.startIndex, to: range.lowerBound)
            result.append(lower..<(lower + text.distance(from: range.lowerBound, to: range.upperBound)))
        }
        return result
    }

    private func distance(_ range: Range<Int>, _ offset: Int) -> Int {
        offset < range.lowerBound ? range.lowerBound - offset : offset - range.upperBound
    }
}
