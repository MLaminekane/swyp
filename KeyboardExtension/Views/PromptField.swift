import SwiftUI
import UIKit
import CoreText
import SharedKit

/// Champ de la demande à l'IA. Ce n'est pas un vrai champ iOS (un clavier ne peut pas se taper
/// dans lui-même) : le texte, le curseur et la sélection sont dessinés ici, et les gestes refont
/// ceux d'iOS : toucher = curseur, double toucher = mot, triple = tout, glisser = déplacer
/// le curseur ou étendre la sélection, appui long = Copier / Coller / Tout sélectionner.
struct PromptField: UIViewRepresentable {
    let line: EditableLine
    let placeholder: String
    let theme: KeyboardTheme
    let edit: ((inout EditableLine) -> Void) -> Void

    func makeUIView(context: Context) -> PromptFieldView {
        PromptFieldView()
    }

    func updateUIView(_ view: PromptFieldView, context: Context) {
        view.edit = edit
        view.configure(line: line, placeholder: placeholder,
                       textColor: UIColor(theme.foreground),
                       placeholderColor: UIColor(theme.secondaryText),
                       tint: UIColor(theme.primaryKey))
    }
}

final class PromptFieldView: UIView, @preconcurrency UIEditMenuInteractionDelegate {
    var edit: ((inout EditableLine) -> Void) -> Void = { _ in }

    private var line = EditableLine()
    private var placeholder = ""
    private var textColor = UIColor.label
    private var placeholderColor = UIColor.secondaryLabel
    private var tint = UIColor.systemBlue
    private let font = UIFont.systemFont(ofSize: 16)
    private static let caretWidth: CGFloat = 2

    /// Décalage horizontal quand le texte dépasse : le curseur reste toujours visible.
    private var scrollX: CGFloat = 0
    private var ctLine: CTLine?
    private let caretLayer = CALayer()

    // Geste en cours.
    private var touchStart: CGPoint?
    private var tapCount = 0
    private var didDrag = false
    private var wordAnchor: Range<Int>?
    private var menuTimer: Timer?
    private var menuShown = false
    private var menuPoint: CGPoint = .zero
    private lazy var menuInteraction = UIEditMenuInteraction(delegate: self)

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        contentMode = .redraw
        isMultipleTouchEnabled = false
        layer.addSublayer(caretLayer)
        addInteraction(menuInteraction)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    func configure(line: EditableLine, placeholder: String, textColor: UIColor,
                   placeholderColor: UIColor, tint: UIColor) {
        let changed = line != self.line
        self.line = line
        self.placeholder = placeholder
        self.textColor = textColor
        self.placeholderColor = placeholderColor
        self.tint = tint
        accessibilityValue = line.isEmpty ? placeholder : line.text
        ctLine = CTLineCreateWithAttributedString(attributed(line.text))
        relayout(restartBlink: changed)
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        relayout(restartBlink: false)
        setNeedsDisplay()
    }

    // MARK: Mise en page

    private func attributed(_ string: String) -> NSAttributedString {
        // Couleur prise dans le contexte : CoreText dessine avec setFillColor.
        NSAttributedString(string: string, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
    }

    private func x(at offset: Int) -> CGFloat {
        guard let ctLine, !line.isEmpty else { return 0 }
        return CTLineGetOffsetForStringIndex(ctLine, line.utf16Offset(of: offset), nil)
    }

    private func offset(atX viewX: CGFloat) -> Int {
        guard let ctLine, !line.isEmpty else { return 0 }
        let index = CTLineGetStringIndexForPosition(ctLine, CGPoint(x: viewX + scrollX, y: 0))
        return index == kCFNotFound ? line.count : line.characterOffset(utf16: index)
    }

    private var textWidth: CGFloat {
        guard let ctLine else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
    }

    private func relayout(restartBlink: Bool) {
        let width = bounds.width - Self.caretWidth - 1
        let caretX = x(at: line.caret)
        if caretX - scrollX > width { scrollX = caretX - width }
        if caretX - scrollX < 0 { scrollX = caretX }
        scrollX = min(max(0, scrollX), max(0, textWidth - width))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caretLayer.backgroundColor = tint.cgColor
        caretLayer.cornerRadius = 1
        caretLayer.frame = CGRect(x: caretX - scrollX, y: (bounds.height - 20) / 2, width: Self.caretWidth, height: 20)
        caretLayer.isHidden = line.hasSelection
        CATransaction.commit()
        if restartBlink || caretLayer.animation(forKey: "blink") == nil { startBlink() }
    }

    /// Curseur fixe pendant la frappe, puis clignotement comme iOS.
    private func startBlink() {
        caretLayer.removeAnimation(forKey: "blink")
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 0]
        blink.keyTimes = [0, 0.5, 1]
        blink.calculationMode = .discrete
        blink.duration = 1
        blink.repeatCount = .infinity
        blink.beginTime = CACurrentMediaTime() + 0.5
        caretLayer.add(blink, forKey: "blink")
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let ascent = font.ascender, descent = -font.descender
        let baseline = (bounds.height - (ascent + descent)) / 2 + descent   // repère retourné (origine en bas)

        if line.hasSelection {
            let lower = x(at: line.selection.lowerBound) - scrollX
            let upper = x(at: line.selection.upperBound) - scrollX
            tint.withAlphaComponent(0.3).setFill()
            UIBezierPath(rect: CGRect(x: lower, y: (bounds.height - 22) / 2, width: upper - lower, height: 22)).fill()
        }

        let drawn: CTLine?
        let originX: CGFloat
        if line.isEmpty {
            drawn = CTLineCreateWithAttributedString(attributed(placeholder))
            originX = Self.caretWidth + 3
            context.setFillColor(placeholderColor.cgColor)
        } else {
            drawn = ctLine
            originX = -scrollX
            context.setFillColor(textColor.cgColor)
        }
        guard let drawn else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = CGPoint(x: originX, y: baseline)
        CTLineDraw(drawn, context)
        context.restoreGState()
    }

    // MARK: Gestes

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        touchStart = point
        tapCount = touch.tapCount
        didDrag = false
        menuShown = false
        wordAnchor = nil
        let offset = offset(atX: point.x)
        if tapCount == 2 {
            let word = line.wordRange(at: offset)
            wordAnchor = word
            edit { $0.select(from: word.lowerBound, to: word.upperBound) }
        } else if tapCount >= 3 {
            edit { $0.selectAll() }
        }
        menuTimer?.invalidate()
        menuTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMenu(at: point) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let start = touchStart, !menuShown else { return }
        let point = touch.location(in: self)
        if !didDrag, abs(point.x - start.x) < 5 { return }
        didDrag = true
        menuTimer?.invalidate()
        let offset = offset(atX: point.x)
        if let word = wordAnchor {
            // Double toucher puis glisser : la sélection s'étend mot par mot depuis le premier mot.
            let target = line.wordRange(at: offset)
            edit { $0.select(from: min(word.lowerBound, target.lowerBound), to: max(word.upperBound, target.upperBound)) }
        } else {
            edit { $0.setCaret(offset) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        menuTimer?.invalidate()
        defer { touchStart = nil }
        guard let touch = touches.first, !didDrag, !menuShown, tapCount == 1 else { return }
        let offset = offset(atX: touch.location(in: self).x)
        // Toucher la sélection : le menu (comme iOS) ; ailleurs : le curseur.
        if line.hasSelection, line.selection.contains(offset) {
            showMenu(at: touch.location(in: self))
        } else {
            edit { $0.setCaret(offset) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        menuTimer?.invalidate()
        touchStart = nil
    }

    private func showMenu(at point: CGPoint) {
        menuShown = true
        menuPoint = point
        menuInteraction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    // MARK: Menu Copier / Coller

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        var actions: [UIAction] = []
        if line.hasSelection {
            let selected = line.selectedText
            actions.append(UIAction(title: tr("Couper")) { [weak self] _ in
                UIPasteboard.general.string = selected
                self?.edit { $0.deleteBackward() }
            })
            actions.append(UIAction(title: tr("Copier")) { _ in UIPasteboard.general.string = selected })
        } else if !line.isEmpty {
            let offset = offset(atX: menuPoint.x)
            actions.append(UIAction(title: tr("Sélectionner")) { [weak self] _ in
                self?.edit { $0.selectWord(at: offset) }
            })
        }
        if UIPasteboard.general.hasStrings {
            actions.append(UIAction(title: tr("Coller")) { [weak self] _ in
                // Lecture au moment du choix seulement (iOS peut demander l'autorisation).
                guard let text = UIPasteboard.general.string else { return }
                let flat = text.replacingOccurrences(of: "\n", with: " ")
                self?.edit { $0.insert(flat) }
            })
        }
        if !line.isEmpty, line.selection != 0..<line.count {
            actions.append(UIAction(title: tr("Tout sélectionner")) { [weak self] _ in
                self?.edit { $0.selectAll() }
            })
        }
        return actions.isEmpty ? nil : UIMenu(children: actions)
    }
}
