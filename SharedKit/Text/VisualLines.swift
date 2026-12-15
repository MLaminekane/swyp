import UIKit

/// Mise en page *estimée* du texte autour du curseur, pour le trackpad vertical.
///
/// iOS ne dit pas au clavier comment l'app replie le texte. On l'estime donc :
/// le texte connu est mis en page avec TextKit, avec la police et la largeur supposées
/// du champ, puis on vise le caractère situé à la même abscisse sur la ligne voisine.
/// Exact dans les champs pleine largeur à la police système (Notes, Mail…), approché
/// ailleurs (bulle de Messages plus étroite, autre police).
///
/// La mise en page est calculée une seule fois par geste : chaque pas vertical n'est
/// ensuite qu'une requête en mémoire, d'où un mouvement fluide.
/// Les positions sont comptées en caractères (graphèmes), comme `adjustTextPosition`.
public final class VisualLineLayout {
    public let text: String
    private let layout = NSLayoutManager()
    private let container: NSTextContainer
    private let storage: NSTextStorage
    /// Position UTF-16 de chaque frontière de caractère (count = nombre de caractères + 1).
    private let boundaries: [Int]

    public var characterCount: Int { boundaries.count - 1 }

    public init?(text: String, width: CGFloat, font: UIFont) {
        guard width > 20, !text.isEmpty else { return nil }
        self.text = text
        storage = NSTextStorage(string: text, attributes: [.font: font])
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        var offsets = [0]
        offsets.reserveCapacity(text.count + 1)
        var offset = 0
        for character in text {
            offset += character.utf16.count
            offsets.append(offset)
        }
        boundaries = offsets
    }

    /// Caractère correspondant à une position UTF-16 (frontière précédente).
    public func characterIndex(forUTF16 position: Int) -> Int {
        var low = 0, high = boundaries.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if boundaries[mid] <= position { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Abscisse du curseur placé avant le caractère `cursor`.
    public func caretX(at cursor: Int) -> CGFloat? {
        caretPosition(atUTF16: boundaries[min(max(cursor, 0), characterCount)])?.x
    }

    /// Position (en caractères) une ligne au-dessus ou au-dessous de `cursor`.
    /// `goalX` : colonne visée, mémorisée au premier pas vertical (comme dans tout éditeur) :
    /// traverser une ligne courte ne décale pas la suite du trajet, qui reste droit.
    /// Au-delà de la première ou de la dernière ligne : début ou fin du texte, comme le trackpad d'iOS.
    /// nil si le curseur ne peut pas bouger.
    public func position(from cursor: Int, up: Bool, goalX: CGFloat? = nil) -> Int? {
        let cursor = min(max(cursor, 0), characterCount)
        guard let caret = caretPosition(atUTF16: boundaries[cursor]) else { return nil }
        let x = goalX ?? caret.x
        let targetY = up ? caret.line.minY - 1 : caret.line.maxY + 1

        guard targetY >= 0 else { return cursor == 0 ? nil : 0 }

        // Ligne vide finale (texte terminé par un retour à la ligne).
        let extra = layout.extraLineFragmentRect
        if !up, extra.height > 0, targetY >= extra.minY, targetY <= extra.maxY {
            return cursor == characterCount ? nil : characterCount
        }
        guard targetY <= layout.usedRect(for: container).maxY else {
            return cursor == characterCount ? nil : characterCount
        }

        let point = CGPoint(x: x, y: targetY)
        let glyph = layout.glyphIndex(for: point, in: container)
        var lineGlyphs = NSRange()
        layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
        let lineChars = layout.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)

        var fraction: CGFloat = 0
        var target = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        if fraction > 0.5 { target += 1 }
        // Ne pas dépasser la fin de la ligne : l'espace ou le retour qui la termine reste après le curseur.
        let ns = storage.string as NSString
        var lineEnd = NSMaxRange(lineChars)
        if lineEnd > lineChars.location, lineEnd <= ns.length,
           let last = UnicodeScalar(ns.character(at: lineEnd - 1)),
           CharacterSet.whitespacesAndNewlines.contains(last) {
            lineEnd -= 1
        }
        target = min(max(target, lineChars.location), lineEnd)

        let result = characterIndex(forUTF16: target)
        return result == cursor ? nil : result
    }

    /// Ligne et abscisse du curseur placé avant la position UTF-16 `index`.
    private func caretPosition(atUTF16 index: Int) -> (line: CGRect, x: CGFloat)? {
        let ns = storage.string as NSString
        if index < ns.length {
            let glyph = layout.glyphIndexForCharacter(at: index)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return (line, line.minX + layout.location(forGlyphAt: glyph).x)
        }
        // Curseur en fin de texte.
        guard ns.length > 0 else { return nil }
        if ns.character(at: ns.length - 1) == 0x0A {
            let extra = layout.extraLineFragmentRect
            return extra.height > 0 ? (extra, extra.minX) : nil
        }
        let glyph = layout.glyphIndexForCharacter(at: ns.length - 1)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        return (line, box.maxX)
    }
}

public enum VisualLines {
    /// Décalage (en caractères) d'une ligne vers le haut ou le bas depuis le curseur
    /// placé entre `before` et `after`. Raccourci pour un calcul ponctuel (et les tests).
    public static func verticalOffset(before: String?, after: String?, up: Bool,
                                      width: CGFloat, font: UIFont) -> Int? {
        let before = before ?? "", after = after ?? ""
        guard let layout = VisualLineLayout(text: before + after, width: width, font: font) else { return nil }
        let cursor = layout.characterIndex(forUTF16: (before as NSString).length)
        return layout.position(from: cursor, up: up).map { $0 - cursor }
    }
}
