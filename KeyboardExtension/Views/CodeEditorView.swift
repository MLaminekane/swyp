import SwiftUI
import UIKit
import SharedKit

// MARK: - Couleurs et texte coloré

/// Couleurs de la coloration syntaxique (proches de celles d'Xcode).
enum CodeStyle {
    static func font(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func color(_ kind: SyntaxToken.Kind, dark: Bool) -> UIColor {
        switch (kind, dark) {
        case (.keyword, true): UIColor(red: 0.99, green: 0.37, blue: 0.64, alpha: 1)
        case (.keyword, false): UIColor(red: 0.61, green: 0.14, blue: 0.58, alpha: 1)
        case (.string, true): UIColor(red: 0.99, green: 0.42, blue: 0.36, alpha: 1)
        case (.string, false): UIColor(red: 0.77, green: 0.10, blue: 0.09, alpha: 1)
        case (.comment, true): UIColor(red: 0.50, green: 0.56, blue: 0.62, alpha: 1)
        case (.comment, false): UIColor(red: 0.36, green: 0.42, blue: 0.47, alpha: 1)
        case (.number, true): UIColor(red: 0.85, green: 0.78, blue: 0.49, alpha: 1)
        case (.number, false): UIColor(red: 0.11, green: 0.00, blue: 0.81, alpha: 1)
        case (.type, true): UIColor(red: 0.36, green: 0.85, blue: 0.90, alpha: 1)
        case (.type, false): UIColor(red: 0.04, green: 0.43, blue: 0.55, alpha: 1)
        case (.function, true): UIColor(red: 0.40, green: 0.69, blue: 1.00, alpha: 1)
        case (.function, false): UIColor(red: 0.20, green: 0.36, blue: 0.70, alpha: 1)
        }
    }

    static func attributed(_ text: String, language: CodeLanguage, dark: Bool, size: CGFloat,
                           base: UIColor) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [.font: font(size: size), .foregroundColor: base])
        let bold = font(size: size, weight: .semibold)
        for token in SyntaxHighlighter.tokens(in: text, language: language) {
            result.addAttribute(.foregroundColor, value: color(token.kind, dark: dark), range: token.range)
            if token.kind == .keyword { result.addAttribute(.font, value: bold, range: token.range) }
        }
        return result
    }

    /// Version SwiftUI (aperçus de l'IA).
    static func text(_ code: String, language: CodeLanguage, dark: Bool, size: CGFloat, base: Color) -> Text {
        let attributed = attributed(code, language: language, dark: dark, size: size, base: UIColor(base))
        guard let converted = try? AttributedString(attributed, including: \.uiKit) else {
            return Text(code).font(.system(size: size, design: .monospaced))
        }
        return Text(converted)
    }
}

// MARK: - Éditeur

/// Zone de code. Comme la demande ✨, ce n'est pas un vrai champ iOS (un clavier ne peut pas
/// se taper dans lui-même) : un UITextView en lecture seule affiche le code coloré, le curseur
/// et la sélection sont dessinés ici. Toucher = curseur, double toucher = mot,
/// appui long puis glisser = sélection.
struct CodeTextView: UIViewRepresentable {
    let line: EditableLine
    let language: CodeLanguage
    let dark: Bool
    let theme: KeyboardTheme
    let edit: ((inout EditableLine) -> Void) -> Void

    func makeUIView(context: Context) -> CodeTextUIView { CodeTextUIView() }

    func updateUIView(_ view: CodeTextUIView, context: Context) {
        view.edit = edit
        view.configure(line: line, language: language, dark: dark,
                       textColor: UIColor(theme.foreground), tint: UIColor(theme.primaryKey))
    }
}

final class CodeTextUIView: UIView {
    var edit: ((inout EditableLine) -> Void) -> Void = { _ in }

    private let textView = UITextView(usingTextLayoutManager: false)
    private let caretLayer = CALayer()
    private var selectionLayers: [CALayer] = []
    private var line = EditableLine()
    private var rendered: (text: String, language: CodeLanguage, dark: Bool)?
    private var dragAnchor: Int?
    private static let fontSize: CGFloat = 14

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = false
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        textView.alwaysBounceVertical = true
        // Le modificateur SwiftUI du clavier ne couvre pas ce défilement UIKit.
        if #available(iOS 26.0, *) {
            textView.topEdgeEffect.isHidden = true
            textView.bottomEdgeEffect.isHidden = true
        }
        textView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        caretLayer.cornerRadius = 1
        textView.layer.addSublayer(caretLayer)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.3
        // Le toucher simple place le curseur tout de suite ; le double le complète par le mot.
        [tap, doubleTap, press].forEach(textView.addGestureRecognizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) indisponible") }

    func configure(line: EditableLine, language: CodeLanguage, dark: Bool, textColor: UIColor, tint: UIColor) {
        let lineChanged = line != self.line
        self.line = line
        if rendered?.text != line.text || rendered?.language != language || rendered?.dark != dark {
            textView.attributedText = CodeStyle.attributed(line.text, language: language, dark: dark,
                                                           size: Self.fontSize, base: textColor)
            rendered = (line.text, language, dark)
        }
        caretLayer.backgroundColor = tint.cgColor
        updateSelection(tint: tint)
        if lineChanged { scrollCaretIntoView() }
    }

    // MARK: Curseur et sélection

    private var layoutManager: NSLayoutManager { textView.layoutManager }
    private var container: NSTextContainer { textView.textContainer }
    private var origin: CGPoint { CGPoint(x: textView.textContainerInset.left, y: textView.textContainerInset.top) }

    /// Rectangle du curseur à une position UTF-16 (coordonnées du contenu du UITextView).
    private func caretRect(utf16: Int) -> CGRect {
        let storage = textView.textStorage
        let length = storage.length
        let lineHeight = CodeStyle.font(size: Self.fontSize).lineHeight
        layoutManager.ensureLayout(for: container)
        var rect: CGRect
        if length == 0 || (utf16 >= length && (storage.string as NSString).character(at: length - 1) == 10) {
            let extra = layoutManager.extraLineFragmentRect
            let y = length == 0 && extra == .zero ? 0 : extra.minY
            rect = CGRect(x: container.lineFragmentPadding, y: y, width: 0, height: lineHeight)
        } else if utf16 >= length {
            let glyph = layoutManager.glyphIndexForCharacter(at: length - 1)
            let bounds = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect = CGRect(x: bounds.maxX, y: bounds.minY, width: 0, height: bounds.height)
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: utf16)
            let bounds = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect = CGRect(x: bounds.minX, y: bounds.minY, width: 0, height: bounds.height)
        }
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func updateSelection(tint: UIColor) {
        selectionLayers.forEach { $0.removeFromSuperlayer() }
        selectionLayers = []
        if line.hasSelection {
            caretLayer.isHidden = true
            let start = line.utf16Offset(of: line.selection.lowerBound)
            let end = line.utf16Offset(of: line.selection.upperBound)
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: start, length: end - start),
                                                  actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs,
                                                  in: container) { [weak self] rect, _ in
                guard let self else { return }
                let layer = CALayer()
                layer.backgroundColor = tint.withAlphaComponent(0.3).cgColor
                layer.frame = rect.offsetBy(dx: self.origin.x, dy: self.origin.y)
                self.textView.layer.insertSublayer(layer, below: self.caretLayer)
                self.selectionLayers.append(layer)
            }
        } else {
            caretLayer.isHidden = false
            let rect = caretRect(utf16: line.utf16Offset(of: line.caret))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            caretLayer.frame = CGRect(x: rect.minX - 1, y: rect.minY, width: 2, height: rect.height)
            CATransaction.commit()
            blink()
        }
    }

    private func blink() {
        caretLayer.removeAnimation(forKey: "blink")
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [1, 1, 0, 0]
        animation.keyTimes = [0, 0.5, 0.55, 1]
        animation.duration = 1
        animation.beginTime = CACurrentMediaTime() + 0.5
        animation.repeatCount = .infinity
        caretLayer.add(animation, forKey: "blink")
    }

    private func scrollCaretIntoView() {
        let rect = caretRect(utf16: line.utf16Offset(of: line.hasSelection ? line.selection.upperBound : line.caret))
        textView.scrollRectToVisible(rect.insetBy(dx: -4, dy: -10), animated: false)
    }

    /// Position (en caractères) sous un point du contenu.
    private func offset(at point: CGPoint) -> Int {
        let length = textView.textStorage.length
        guard length > 0 else { return 0 }
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        if local.y > layoutManager.usedRect(for: container).maxY { return line.count }
        var fraction: CGFloat = 0
        let index = layoutManager.characterIndex(for: local, in: container,
                                                 fractionOfDistanceBetweenInsertionPoints: &fraction)
        var utf16 = index
        // Au-delà de la moitié du caractère : après lui (sauf un retour à la ligne : on reste en fin de ligne).
        if fraction > 0.5, (textView.textStorage.string as NSString).character(at: index) != 10 { utf16 += 1 }
        return line.characterOffset(utf16: min(utf16, length))
    }

    // MARK: Gestes

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let position = offset(at: gesture.location(in: textView))
        edit { $0.setCaret(position) }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        let position = offset(at: gesture.location(in: textView))
        edit { $0.selectWord(at: position) }
    }

    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
        let position = offset(at: gesture.location(in: textView))
        switch gesture.state {
        case .began:
            dragAnchor = position
            edit { $0.setCaret(position) }
        case .changed:
            guard let anchor = dragAnchor else { return }
            edit { $0.select(from: anchor, to: position) }
        default:
            dragAnchor = nil
        }
    }
}

// MARK: - Panneau du mode développeur

struct CodePanelView: View {
    let code: CodeController
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsDiff = false

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 6) {
            header.frame(height: 32)
            ZStack(alignment: .top) {
                content
                if let notice = code.notice {
                    Text(notice)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.foreground)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.popup))
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.key.opacity(0.6)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            bottomBar.frame(height: 32)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .animation(.easeOut(duration: 0.15), value: code.notice)
        .onChange(of: code.phase) { showsDiff = false }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Automatique (\(code.detectedLanguage.displayName))") { code.languageOverride = nil }
                Divider()
                ForEach(CodeLanguage.allCases, id: \.self) { language in
                    Button(language.displayName) { code.languageOverride = language }
                }
            } label: {
                chip(code.language.displayName + (code.languageOverride == nil ? " · auto" : ""),
                     symbol: "chevron.left.forwardslash.chevron.right")
            }
            .accessibilityLabel("Langage")

            Menu {
                ForEach(code.availableProviders) { provider in
                    Button {
                        code.provider = provider
                    } label: {
                        if provider == code.provider {
                            Label(provider.displayName, systemImage: "checkmark")
                        } else {
                            Text(provider.displayName)
                        }
                    }
                }
            } label: {
                chip(code.provider.displayName, symbol: "sparkles")
            }
            .accessibilityLabel("IA utilisée")

            Spacer(minLength: 0)

            iconButton("doc.on.clipboard", label: tr("Coller")) { code.paste() }
            iconButton("doc.on.doc", label: tr("Copier")) { code.copy() }
            iconButton("trash", label: tr("Tout effacer")) { code.clear() }

            Button {
                feedback.selectionChanged()
                code.insertIntoDocument()
            } label: {
                Text("Insérer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(theme.primaryKey.opacity(code.buffer.isEmpty ? 0.4 : 1)))
            }
            .buttonStyle(.plain)
            .disabled(code.buffer.isEmpty)
            .accessibilityHint("Insère le code dans l'app")

            iconButton("xmark", label: tr("Fermer l'éditeur")) { code.close() }
        }
        .environment(\.symbolVariants, .none)
    }

    private func chip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(theme.foreground)
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Capsule().fill(theme.key.opacity(0.6)))
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            feedback.selectionChanged()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(theme.foreground)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Contenu

    @ViewBuilder
    private var content: some View {
        switch code.phase {
        case .editing:
            ZStack(alignment: .topLeading) {
                CodeTextView(line: code.buffer, language: code.language, dark: dark, theme: theme, edit: code.edit)
                if code.buffer.isEmpty {
                    Text("Décris ce que tu veux puis touche Générer, ou colle du code à analyser.")
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
        case .running:
            response(showsProgress: true)
        case .result:
            if showsDiff, let diff = code.diff {
                diffView(diff)
            } else {
                response(showsProgress: false)
            }
        case .failed(_, let message):
            PanelMessage(symbol: "exclamationmark.triangle", text: message, theme: theme)
        }
    }

    private func response(showsProgress: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if showsProgress, code.streamedText.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().tint(theme.foreground)
                            Text("\(code.provider.displayName) réfléchit…").foregroundStyle(theme.secondaryText)
                        }
                    }
                    CodeAwareText(text: code.streamedText, theme: theme, dark: dark, size: 14,
                                  fallbackLanguage: code.language)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(10)
            }
            .onChange(of: code.streamedText) {
                if showsProgress { reader.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func diffView(_ lines: [DiffLine]) -> some View {
        let summary = CodeDiff.summary(lines)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("+\(summary.added)  −\(summary.removed)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .padding(.bottom, 6)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 6) {
                        Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                            .foregroundStyle(diffColor(line.kind))
                        CodeStyle.text(line.text.isEmpty ? " " : line.text, language: code.language, dark: dark,
                                       size: 13, base: theme.foreground)
                            .strikethrough(line.kind == .removed, color: theme.secondaryText)
                            .opacity(line.kind == .removed ? 0.75 : 1)
                    }
                    .font(.system(size: 13, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(diffColor(line.kind).opacity(line.kind == .same ? 0 : 0.16))
                }
            }
            .padding(10)
        }
    }

    private func diffColor(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: Color.green
        case .removed: Color.red
        case .same: theme.secondaryText
        }
    }

    // MARK: Barre du bas : outils IA ou actions sur le résultat

    @ViewBuilder
    private var bottomBar: some View {
        switch code.phase {
        case .editing:
            HStack(spacing: 6) {
                Button {
                    feedback.selectionChanged()
                    code.run(.code)
                } label: {
                    Label("Générer", systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(theme.primaryKey))
                }
                .fixedSize()
                .buttonStyle(.plain)
                .accessibilityHint("Génère du code à partir de ta demande avec \(code.provider.displayName)")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([DevTool.debug, .explain, .refactor, .tests], id: \.self) { tool in
                            Button {
                                feedback.selectionChanged()
                                code.run(tool)
                            } label: {
                                Label(tool.title, systemImage: tool.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(theme.foreground)
                                    .padding(.horizontal, 10)
                                    .frame(height: 30)
                                    .background(Capsule().fill(theme.key.opacity(0.6)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .environment(\.symbolVariants, .none)
        case .running:
            HStack { actionButton(tr("Arrêter"), prominent: false) { code.stop() } }
        case .result:
            HStack(spacing: 6) {
                actionButton(tr("Retour"), prominent: false) { code.backToEditor() }
                if code.diff != nil {
                    actionButton(showsDiff ? tr("Réponse") : tr("Avant / après"), prominent: false) { showsDiff.toggle() }
                }
                if code.generatedCode != nil {
                    actionButton(tr("Copier le code"), prominent: false) { code.copyGeneratedCode() }
                    actionButton(tr("Appliquer"), prominent: true) { code.applyGeneratedCode() }
                }
            }
        case .failed:
            HStack(spacing: 6) {
                actionButton(tr("Retour"), prominent: false) { code.backToEditor() }
                actionButton(tr("Réessayer"), prominent: true) { code.retry() }
            }
        }
    }

    private func actionButton(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button {
            feedback.selectionChanged()
            action()
        } label: {
            Text(title)
                .font(.system(size: 14, weight: prominent ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(prominent ? Color.white : theme.foreground)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(prominent ? theme.primaryKey : theme.key.opacity(0.6)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Barre développeur

/// Remplace la barre de suggestions en mode développeur : Tab, Esc et les signes du code.
struct DevBarView: View {
    let code: CodeController
    let feedback: KeyFeedback
    let theme: KeyboardTheme

    var body: some View {
        HStack(spacing: 5) {
            ForEach(CodeController.DevKey.allCases, id: \.self) { key in
                Button {
                    feedback.keyDown(.space)
                    code.press(key)
                } label: {
                    Text(key.rawValue)
                        .font(.system(size: key == .tab || key == .escape ? 14 : 16,
                                      weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(theme.foreground)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(key == .tab || key == .escape ? theme.specialKey : theme.key))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(key == .escape ? tr("Échap") : key.rawValue)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}

// MARK: - Réponse de l'IA avec code coloré

/// Texte d'une réponse de l'IA : les blocs ``` sont colorés et en police à chasse fixe.
/// Sans bloc de code, rendu identique à un texte simple.
struct CodeAwareText: View {
    let text: String
    let theme: KeyboardTheme
    let dark: Bool
    var size: CGFloat = 16
    /// Langage d'un bloc sans indication (```).
    var fallbackLanguage: CodeLanguage? = nil

    var body: some View {
        let segments = CodeBlocks.segments(of: text)
        if !segments.contains(where: { if case .code = $0 { true } else { false } }) {
            Text(text)
                .font(.system(size: size))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let paragraph):
                        Text(paragraph).font(.system(size: size))
                    case .code(let code, let language):
                        let resolved = language ?? fallbackLanguage ?? CodeLanguage.detect(code)
                        CodeStyle.text(code, language: resolved, dark: dark, size: size - 2, base: theme.foreground)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.background.opacity(0.5)))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
