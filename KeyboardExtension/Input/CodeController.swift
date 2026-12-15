import UIKit
import SharedKit

/// Mode développeur : un petit éditeur de code tenu par le clavier lui-même.
///
/// Un clavier ne peut pas ouvrir de fenêtre par-dessus l'app : l'éditeur « sort » du clavier
/// en l'agrandissant vers le haut. Les touches tapent dans l'éditeur, pas dans l'app ;
/// « Insérer » envoie le code dans le champ de l'app, n'importe laquelle.
///
/// IA : rien n'est envoyé sans un toucher sur un outil (Déboguer, Expliquer…), avec l'IA
/// choisie dans l'en-tête de l'éditeur.
@MainActor
@Observable
final class CodeController: KeyboardSearchField {
    enum Phase: Equatable {
        case editing
        case running(DevTool)
        case result(DevTool, String)
        case failed(DevTool, String)
    }

    private let state: KeyboardState
    @ObservationIgnored weak var controller: UIInputViewController?
    /// Code inséré dans l'app : majuscule et barre à rafraîchir.
    @ObservationIgnored var onTextChanged: (() -> Void)?

    /// Le code en cours. Gardé en mémoire à la fermeture (rouvrir reprend où on en était),
    /// jamais écrit sur le disque.
    private(set) var buffer = EditableLine()
    private(set) var phase: Phase = .editing
    private(set) var streamedText = ""
    /// Code de départ envoyé à l'IA, pour la comparaison avant / après.
    private(set) var sentCode = ""
    /// Message bref sous l'en-tête (« Code copié », erreur…).
    private(set) var notice: String?

    /// Langage choisi à la main ; nil = détection automatique.
    var languageOverride: CodeLanguage? {
        didSet { refreshLanguage() }
    }
    private(set) var detectedLanguage: CodeLanguage = .plain
    var language: CodeLanguage { languageOverride ?? detectedLanguage }

    /// Le choix manuel de l’éditeur ne vaut que pour son ouverture en cours.
    private var overrideProvider: AIProvider?
    var provider: AIProvider {
        get { overrideProvider ?? state.settings.aiProvider }
        set { overrideProvider = newValue }
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var detectTask: Task<Void, Never>?

    private let stream: AIController.Stream

    init(state: KeyboardState, stream: @escaping AIController.Stream = AIController.defaultStream) {
        self.stream = stream
        self.state = state
    }

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    var isOpen: Bool { state.panel == .code }

    /// IA proposées : celles qui ont une clé (Apple n'en demande pas).
    var availableProviders: [AIProvider] {
        AIProvider.allCases.filter { !$0.requiresKey || APIKeyStore(provider: $0).hasKey }
    }

    // MARK: Ouverture

    /// Ouvre l'éditeur. Éditeur vide et texte sélectionné dans l'app : on part de la sélection.
    /// L'app peut n'en transmettre qu'une partie (Notes coupe les longues sélections et les blocs
    /// de code) : la taille reprise est affichée, et un bloc vide n'est pas repris du tout.
    func open() {
        overrideProvider = nil
        if buffer.isEmpty, let selected = proxy?.selectedText, !selected.isEmpty {
            if AITextScope(selected: selected, before: nil, after: nil).isEmptyCodeBlock {
                show(tr("L'app n'a transmis que les délimiteurs du bloc : copie le code puis touche Coller."), seconds: 6)
            } else {
                buffer = EditableLine(selected)
                let lines = selected.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
                show(tr("Sélection reprise : \(lines) ligne\(lines > 1 ? "s" : ""), \(selected.count) caractères. ")
                     + tr("S'il en manque, copie-la puis touche Coller."), seconds: 5)
            }
        }
        refreshLanguage()
        phase = .editing
        state.assign(\.showsToolbar, false)
        state.assign(\.mode, .letters)
        state.assign(\.shift, .off)
        state.panel = .code
    }

    func close() {
        cancelRunning()
        phase = .editing
        streamedText = ""
        if state.panel == .code { state.panel = .keys }
    }

    // MARK: Frappe (touches du clavier)

    var isSearching: Bool { isOpen }

    func appendToSearch(_ text: String) {
        guard phase == .editing else { return }
        edit { CodeEditing.type(text, in: &$0) }
        if state.shift == .on { state.assign(\.shift, .off) }
    }

    func deleteInSearch() {
        guard phase == .editing else { return }
        edit { CodeEditing.deleteBackward(in: &$0) }
    }

    func newline() {
        guard phase == .editing else { return }
        let language = language
        edit { CodeEditing.newline(in: &$0, language: language) }
    }

    /// Appelé quand le clavier se cache ou qu'un autre panneau s'ouvre : l'éditeur se ferme.
    func endSearch(returnToPanel: Bool) {
        if !returnToPanel { close() }
    }

    func moveInSearch(characters: Int, words: Int) {
        moveCaret(characters: characters, words: words, lines: 0)
    }

    func moveCaret(characters: Int, words: Int, lines: Int) {
        guard phase == .editing else { return }
        edit {
            if words != 0 { $0.moveCaret(words: words) } else if characters != 0 { $0.moveCaret(by: characters) }
            if lines != 0 { CodeEditing.moveCaret(lines: lines, in: &$0) }
        }
    }

    /// Gestes sur l'éditeur (toucher, double toucher, sélection).
    func edit(_ change: (inout EditableLine) -> Void) {
        var line = buffer
        change(&line)
        guard line != buffer else { return }
        let textChanged = line.text != buffer.text
        buffer = line
        if textChanged { scheduleLanguageRefresh() }
    }

    // MARK: Barre développeur

    enum DevKey: String, CaseIterable {
        case tab = "Tab", escape = "Esc", braces = "{ }", brackets = "[ ]", parentheses = "( )"
        case semicolon = ";", equals = "=", angles = "< >"
    }

    func press(_ key: DevKey) {
        if key == .escape { escape(); return }
        guard phase == .editing else { return }
        edit { line in
            switch key {
            case .tab: CodeEditing.tab(in: &line)
            case .braces: CodeEditing.insertPair("{", "}", in: &line)
            case .brackets: CodeEditing.insertPair("[", "]", in: &line)
            case .parentheses: CodeEditing.insertPair("(", ")", in: &line)
            case .angles: CodeEditing.insertPair("<", ">", in: &line)
            case .semicolon: line.insert(";")
            case .equals: line.insert("=")
            case .escape: break
            }
        }
    }

    /// Esc : quitte le résultat de l'IA, sinon replie la sélection, sinon ferme l'éditeur.
    func escape() {
        if phase != .editing {
            backToEditor()
        } else if buffer.hasSelection {
            edit { $0.setCaret($0.selection.upperBound) }
        } else {
            close()
        }
    }

    // MARK: En-tête

    /// Insère le code dans le champ de l'app (remplace la sélection de l'app s'il y en a une).
    func insertIntoDocument() {
        guard let proxy, !buffer.isEmpty else { return }
        proxy.insertText(buffer.text)
        close()
        onTextChanged?()
    }

    /// Colle le presse-papiers au curseur de l'éditeur.
    func paste() {
        guard state.hasFullAccess else { show(tr("Coller nécessite l'Accès complet.")); return }
        Task { [weak self] in
            let read = await PasteboardReader.readString()
            guard let self else { return }
            guard case .some(let text) = read, let text, !text.isEmpty else {
                self.show(read == nil ? tr("iOS n'a pas laissé lire le presse-papiers.") : tr("Presse-papiers vide."))
                return
            }
            self.edit { $0.insert(text) }
        }
    }

    /// Copie la sélection de l'éditeur, sinon tout le code.
    func copy() {
        guard state.hasFullAccess else { show(tr("Copier nécessite l'Accès complet.")); return }
        let text = buffer.hasSelection ? buffer.selectedText : buffer.text
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        show(buffer.hasSelection ? tr("Sélection copiée") : tr("Code copié"))
    }

    func clear() {
        edit { $0 = EditableLine() }
        languageOverride = nil
    }

    // MARK: IA (toucher explicite uniquement)

    func run(_ tool: DevTool) {
        guard state.hasFullAccess else { show(tr("L'IA nécessite l'Accès complet.")); return }
        let code = buffer.text
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            show(tool == .code ? tr("Décris ce que le code doit faire.") : tr("Écris ou colle du code d'abord."))
            return
        }
        let text: String
        if tool == .code {
            text = language == .plain ? code : "Langage demandé — \(language.displayName)\n\n\(code)"
        } else {
            text = language == .plain ? code : "```\(language.rawValue)\n\(code)\n```"
        }
        guard text.count <= AIConfiguration.maxInputCharacters else {
            show(tr("Code trop long (plus de \(AIConfiguration.maxInputCharacters) caractères)."))
            return
        }
        let provider = provider
        let key = provider.requiresKey ? APIKeyStore(provider: provider).read() ?? "" : ""
        guard !provider.requiresKey || !key.isEmpty else {
            phase = .failed(tool, AIError.missingKey(provider).localizedDescription)
            return
        }
        let model = state.settings.aiModel(for: provider)
        let preferences = state.settings.aiInstructions[provider.rawValue] ?? ""
        cancelRunning()
        sentCode = code
        streamedText = ""
        phase = .running(tool)
        task = Task { [weak self, stream] in
            do {
                let result = try await stream(provider, model, .development(tool), text, key, preferences) { partial in
                    guard !Task.isCancelled else { return }
                    self?.streamedText = partial
                }
                guard let self, !Task.isCancelled else { return }
                if result.isEmpty {
                    self.phase = .failed(tool, tr("Réponse vide."))
                } else {
                    self.streamedText = result
                    self.phase = .result(tool, result)
                }
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed(tool, Self.message(for: error))
            }
        }
    }

    /// Code produit par l'IA : blocs ``` ; sinon toute la réponse pour les outils qui ne
    /// renvoient que du code (écrire, refactoriser, tests).
    var generatedCode: String? {
        guard case .result(let tool, let response) = phase else { return nil }
        if let code = CodeBlocks.code(in: response) { return code }
        switch tool {
        case .code, .refactor, .tests: return response.trimmingCharacters(in: .whitespacesAndNewlines)
        case .debug, .explain: return nil
        }
    }

    /// Avant / après : le code envoyé comparé au code produit.
    var diff: [DiffLine]? {
        guard let generated = generatedCode, !sentCode.isEmpty, phase.tool != .code else { return nil }
        return CodeDiff.lines(from: sentCode, to: generated)
    }

    /// Copie uniquement le code généré (sans les explications).
    func copyGeneratedCode() {
        guard let code = generatedCode else { return }
        guard state.hasFullAccess else { show(tr("Copier nécessite l'Accès complet.")); return }
        UIPasteboard.general.string = code
        show(tr("Code copié"))
    }

    /// Remplace le code de l'éditeur par celui de l'IA.
    func applyGeneratedCode() {
        guard let code = generatedCode else { return }
        buffer = EditableLine(code)
        refreshLanguage()
        backToEditor()
    }

    func stop() {
        cancelRunning()
        backToEditor()
    }

    func backToEditor() {
        cancelRunning()
        streamedText = ""
        phase = .editing
    }

    func retry() {
        switch phase {
        case .result(let tool, _), .failed(let tool, _): run(tool)
        default: break
        }
    }

    // MARK: Interne

    private func refreshLanguage() {
        detectTask?.cancel()
        detectTask = nil
        let detected = CodeLanguage.detect(buffer.text)
        if detected != detectedLanguage { detectedLanguage = detected }
    }

    /// Pendant la frappe, la détection attend une courte pause plutôt que de tourner à chaque touche.
    private func scheduleLanguageRefresh() {
        detectTask?.cancel()
        detectTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refreshLanguage()
        }
    }

    private func cancelRunning() {
        task?.cancel()
        task = nil
    }

    private func show(_ message: String, seconds: Double = 2.5) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? AIError { return error.localizedDescription }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return tr("Pas de connexion Internet.")
            case .timedOut: return tr("Délai dépassé. Réessaie.")
            default: return tr("Erreur réseau : \(error.localizedDescription)")
            }
        }
        return error.localizedDescription
    }
}

extension CodeController.Phase {
    var tool: DevTool? {
        switch self {
        case .editing: nil
        case .running(let tool), .result(let tool, _), .failed(let tool, _): tool
        }
    }
}
