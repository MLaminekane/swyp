import UIKit
import SharedKit

/// Relie le moteur de suggestions au champ de texte : barre de suggestions,
/// autocorrection en fin de mot, annulation, apprentissage et langue en cours.
@MainActor
final class SuggestionController {
    private let state: KeyboardState
    weak var controller: UIInputViewController?
    /// Snippets : proposés dans la barre pendant la frappe d'un raccourci.
    weak var snippets: SnippetController?

    private var engine: SuggestionEngine?
    private var learningIsPersistent = false
    private var lastLanguageSample: String?
    private let detector = LanguageDetector()
    private var updateTask: Task<Void, Never>?
    private var lexiconTask: Task<Void, Never>?
    private var lexiconAccess: Bool?
    private var lastResult: SuggestionResult?

    /// Dernière autocorrection, annulable par le retour arrière qui suit immédiatement.
    var pendingUndo: AutocorrectionRecord? {
        didSet { grammarUndo = nil }
    }
    /// La dernière insertion venait de la barre (suivie d'un espace automatique).
    var lastInsertWasSuggestion = false

    /// Dernier mot inséré par un swipe, tant qu'aucune autre action n'a eu lieu.
    struct SwipeInsertion {
        var inserted: String
        var alternatives: [String]
        let addedSpace: Bool
    }
    var activeSwipe: SwipeInsertion?

    init(state: KeyboardState) {
        self.state = state
    }

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }

    private var grammarTask: Task<Void, Never>?
    private var offered: (sample: GrammarSample, suggestion: Suggestion)?
    private var grammarUndo: (sample: GrammarSample, replacement: String)?
    private var ignored: GrammarSample?

    private func cancelGrammar() {
        grammarTask?.cancel()
        grammarTask = nil
        offered = nil
    }

    private func grammarSample() -> GrammarSample? {
        guard state.settings.grammarEnabled, state.settings.predictionsEnabled,
              state.panel == .keys, !state.isTrackpadActive, !state.showsToolbar,
              activeSwipe == nil, let proxy, !policy.sensitive,
              proxy.autocorrectionType != .no, proxy.selectedText?.isEmpty != false,
              proxy.documentContextAfterInput?.first?.isWhitespace != false,
              let before = proxy.documentContextBeforeInput else { return nil }
        return GrammarSample(before, document: proxy.swypDocumentID)
    }

    private func scheduleGrammar() {
        guard state.settings.showsMainBar, state.settings.grammarEnabled, state.settings.predictionsEnabled else { return }
        grammarTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(380))
                guard let sample = self?.grammarSample() else { return }
                if self?.ignored == sample { return }
                self?.ignored = nil
                let correction: String
                if let local = sample.local {
                    correction = local
                } else {
                    // Réserver le modèle aux pauses après une frontière de mot.
                    guard !sample.ending.isEmpty, sample.phrase.split(separator: " ").count >= 2,
                          !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                    try await Task.sleep(for: .milliseconds(620))
                    guard self?.grammarSample() == sample else { return }
                    let result = try await AppleIntelligenceClient.stream(
                        model: .onDevice, action: .fix, text: sample.phrase,
                        preferences: "Correct only grammatical agreement of the last word. Keep all other words exactly unchanged. Return the sentence in its original language.",
                        onText: { _ in })
                    guard let change = sample.checkedChange(result, language: self?.state.language ?? .french) else { return }
                    correction = change
                }
                guard !Task.isCancelled, let self, self.grammarSample() == sample else { return }
                let item = Suggestion(text: correction, kind: .grammar, reference: UUID().uuidString)
                self.offered = (sample, item)
                var items = self.state.suggestions.filter { $0.kind != .grammar && $0.text != correction }
                items.insert(item, at: min(1, items.count))
                self.state.assign(\.suggestions, Array(items.prefix(3)))
            } catch {
                // Annulation ou modèle indisponible, conserver les prédictions classiques.
            }
        }
    }

    private func acceptGrammar(_ item: Suggestion, in proxy: UITextDocumentProxy) -> Bool {
        guard let offered, offered.suggestion == item, grammarSample() == offered.sample else { return false }
        let sample = offered.sample
        let replacement = item.text + sample.ending
        cancelGrammar()
        for _ in 0..<(sample.word.count + sample.ending.count) { proxy.deleteBackward() }
        proxy.insertText(replacement)
        grammarUndo = (sample, replacement)
        return false
    }

    // MARK: Préparation

    /// Crée le moteur, ou change l'endroit où l'on apprend si l'Accès complet a changé.
    /// Sans Accès complet, l'App Group est inaccessible : l'apprentissage reste en mémoire.
    func prepare() {
        // Une langue désactivée dans l'app ne doit plus servir, même si elle était en cours.
        if !state.settings.languages.contains(state.language), let first = state.settings.languages.first {
            state.assign(\.language, first)
            lastLanguageSample = nil
        }
        defer { engine?.languages = state.settings.languages }
        let persistent = state.hasFullAccess && state.settings.learningEnabled
        guard engine == nil || persistent != learningIsPersistent ||
                (engine?.personal != nil) != state.settings.learningEnabled else { return }
        lastResult = nil
        let lexicon: PersonalLexicon?
        if !state.settings.learningEnabled {
            lexicon = nil
        } else if persistent {
            lexicon = (try? PersonalLexicon(url: PersonalLexicon.sharedURL)) ?? (try? PersonalLexicon(url: nil))
        } else {
            lexicon = try? PersonalLexicon(url: nil)
        }
        if let engine {
            engine.personal = lexicon
            engine.rejectedCorrections.removeAll()
        } else {
            engine = SuggestionEngine(personal: lexicon, spellChecker: SystemSpellChecker())
        }
        learningIsPersistent = persistent
    }

    /// Lexique iOS : noms des contacts et remplacements de texte (Réglages › Clavier).
    func loadSupplementaryLexicon() {
        let access = state.hasFullAccess
        guard lexiconAccess != access else { return }
        lexiconTask?.cancel()
        lexiconAccess = nil
        engine?.shortcuts = [:]
        engine?.contactNames = []
        lexiconTask = Task { [weak self] in
            guard let controller = self?.controller else { return }
            let lexicon = await controller.requestSupplementaryLexicon()
            guard !Task.isCancelled, self?.state.hasFullAccess == access else { return }
            var shortcuts: [String: String] = [:]
            var names: Set<String> = []
            for entry in lexicon.entries {
                if entry.userInput.lowercased() == entry.documentText.lowercased() {
                    entry.documentText.split(separator: " ").forEach { names.insert($0.lowercased()) }
                } else {
                    shortcuts[entry.userInput.lowercased()] = entry.documentText
                }
            }
            self?.engine?.shortcuts = shortcuts
            self?.engine?.contactNames = names
            self?.lexiconAccess = access
        }
    }

    private var warmUpTask: Task<Void, Never>?

    /// Juste après l'apparition du clavier : dictionnaires système chargés d'avance
    /// (langue en cours d'abord), au lieu de figer la barre à la première faute de frappe.
    func warmUpSpellChecker() {
        warmUpTask?.cancel()
        warmUpTask = Task { [weak self] in
            guard let state = self?.state else { return }
            for language in [state.language] + state.settings.languages.filter({ $0 != state.language }) {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                self.engine?.warmUpSpellChecker(language)
            }
        }
    }

    func endSession() {
        warmUpTask?.cancel()
        ignored = nil
        grammarUndo = nil
        updateTask?.cancel()
        lexiconTask?.cancel()
        lastLanguageSample = nil
        engine?.rejectedCorrections.removeAll()
        if engine?.personal?.isPersistent == false { engine?.personal = nil }
        clear()
    }

    // MARK: Règles du champ

    /// Pas de suggestions ni d'apprentissage dans les champs sensibles ou techniques.
    private var policy: (predictions: Bool, autocorrect: Bool, learning: Bool, sensitive: Bool) {
        guard let proxy else { return (false, false, false, true) }
        let blockedKeyboards: [UIKeyboardType] = [.URL, .emailAddress, .numberPad, .phonePad, .decimalPad,
                                                  .asciiCapableNumberPad, .namePhonePad, .twitter]
        let sensitiveContent: [UITextContentType] = [.URL, .emailAddress, .username, .password, .newPassword,
                                                     .oneTimeCode, .creditCardNumber]
        let keyboardType = proxy.keyboardType
        let contentType = proxy.textContentType
        let sensitive = proxy.isSecureTextEntry == true
            || blockedKeyboards.contains { $0 == keyboardType }
            || sensitiveContent.contains { $0 == contentType }
        let settings = state.settings
        return (settings.barEnabled && settings.predictionsEnabled && !sensitive,
                settings.autocorrectionEnabled && !sensitive && proxy.autocorrectionType != .no,
                settings.learningEnabled && !sensitive,
                sensitive)
    }

    /// Le swipe n'a pas de sens dans les champs e-mail, URL, chiffres…
    var allowsSwipe: Bool { state.settings.swipeEnabled && !policy.sensitive }

    private func context() -> TypingContext {
        Tokenizer.context(before: proxy?.documentContextBeforeInput, language: state.language)
    }

    // MARK: Barre de suggestions

    /// Recalcule la barre juste après la frappe : la touche s'affiche d'abord,
    /// et un nouveau caractère annule le calcul devenu inutile.
    func scheduleUpdate() {
        cancelGrammar()
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            // Regrouper insertText et les notifications successives du même changement.
            do { try await Task.sleep(for: .milliseconds(12)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.updateNow()
        }
    }

    private func updateNow() {
        guard let engine else { return }
        let rules = policy
        guard !rules.sensitive else {
            activeSwipe = nil
            pendingUndo = nil
            clear()
            return
        }
        // Après un swipe : le mot inséré au milieu, ses alternatives autour.
        if let swipe = activeSwipe {
            var items = swipe.alternatives.prefix(2).map { Suggestion(text: $0, kind: .swipe) }
            items.insert(Suggestion(text: swipe.inserted, kind: .swipe, isAutocorrection: true), at: min(1, items.count))
            state.assign(\.suggestions, items)
            state.assign(\.hasPendingAutocorrection, false)
            return
        }
        // Raccourci de snippet en cours (« ;ad ») : les snippets correspondants prennent la barre.
        if let items = snippets?.barSuggestions(), !items.isEmpty {
            lastResult = nil
            state.assign(\.suggestions, items)
            state.assign(\.hasPendingAutocorrection, false)
            return
        }
        guard rules.predictions || rules.autocorrect else {
            clear()
            return
        }
        let before = proxy?.documentContextBeforeInput ?? ""
        if before.last?.isWhitespace == true { detectLanguage(before) }
        let context = Tokenizer.context(before: before, language: state.language)
        guard !isProtected(before: before, context: context) else { clear(); return }
        let typingShortcut = snippets?.isTypingShortcut(before: before) == true
        let result = engine.suggestions(for: context, language: state.language,
                                        autocorrect: rules.autocorrect && !typingShortcut)
        lastResult = result
        if !typingShortcut { scheduleGrammar() }
        state.assign(\.suggestions, rules.predictions ? result.suggestions : [])
        state.assign(\.hasPendingAutocorrection, rules.predictions && result.autocorrection != nil)
    }

    func clear() {
        cancelGrammar()
        lastResult = nil
        state.assign(\.suggestions, [])
        state.assign(\.hasPendingAutocorrection, false)
    }

    /// Même dans Notes, un identifiant, une adresse ou une sélection ne doit pas
    /// être remplacé ou appris comme s’il s’agissait d’un mot entier.
    private func isProtected(before: String, context: TypingContext) -> Bool {
        if proxy?.selectedText?.isEmpty == false { return true }
        if let next = proxy?.documentContextAfterInput?.first, next.isLetter || next.isNumber || next == "_" { return true }
        let tail = before.suffix(120)
        let token = tail.lastIndex(where: \.isWhitespace).map { tail[tail.index(after: $0)...] } ?? tail
        return token.contains { $0.isNumber || "@#_/\\".contains($0) } ||
            (token.contains(".") && !context.currentWord.isEmpty)
    }

    // MARK: Fin de mot

    /// À appeler AVANT d'insérer un séparateur (espace, ponctuation, retour) :
    /// applique l'autocorrection au mot en cours et l'apprend.
    func finishWord(separator: String) -> AutocorrectionRecord? {
        updateTask?.cancel()
        guard let engine, let proxy else { return nil }
        let rules = policy
        guard !rules.sensitive else { return nil }
        let before = proxy.documentContextBeforeInput ?? ""
        let context = Tokenizer.context(before: before, language: state.language)
        let typed = context.currentWord
        guard !typed.isEmpty, !isProtected(before: before, context: context) else { return nil }
        // Raccourci de snippet inconnu (« ;xyz ») : ni corrigé ni appris.
        if snippets?.isTypingShortcut(before: before) == true { return nil }
        // Mot swipé : déjà choisi et appris, on n'y touche pas.
        if let swipe = activeSwipe, swipe.inserted.hasSuffix(typed) {
            detectLanguage()
            return nil
        }
        var record: AutocorrectionRecord?
        if rules.autocorrect {
            // Résultat déjà calculé pour ce mot si possible, sinon calcul immédiat.
            let correction = lastResult?.context == context && lastResult?.language == state.language
                ? lastResult?.autocorrection
                : engine.autocorrection(for: context, language: state.language)
            if let correction {
                for _ in 0..<typed.count { proxy.deleteBackward() }
                proxy.insertText(correction.text)
                record = AutocorrectionRecord(original: typed, replacement: correction.text, separator: separator)
            }
        }
        if rules.learning, record == nil {
            engine.learn(typed, previous: context.previousWords.last, accepted: false,
                         atSentenceStart: context.isSentenceStart)
        }
        detectLanguage()
        return record
    }

    /// Retour arrière juste après une autocorrection : remet le mot tapé
    /// et ne le corrige plus pendant la session.
    func undoAutocorrectionIfPossible() -> Bool {
        if let (sample, replacement) = grammarUndo, let proxy {
            grammarUndo = nil
            let corrected = sample.phrase.dropLast(sample.word.count) + replacement
            guard !policy.sensitive, proxy.swypDocumentID == sample.document,
                  proxy.selectedText?.isEmpty != false,
                  proxy.documentContextBeforeInput?.hasSuffix(corrected) == true else { return false }
            for _ in 0..<replacement.count { proxy.deleteBackward() }
            proxy.insertText(sample.word + sample.ending)
            ignored = sample
            return true
        }
        guard let record = pendingUndo, let proxy else { return false }
        pendingUndo = nil
        guard record.canUndo(before: proxy.documentContextBeforeInput) else { return false }
        for _ in 0..<record.charactersToDelete { proxy.deleteBackward() }
        proxy.insertText(record.restoredText)
        engine?.rejectedCorrections.insert(record.original.lowercased())
        if policy.learning {
            engine?.learn(record.original, previous: nil, accepted: true, atSentenceStart: false)
        }
        return true
    }

    // MARK: Choix d'une suggestion

    /// Remplace le mot en cours par la suggestion et ajoute un espace.
    /// Renvoie vrai si un espace a été ajouté.
    func accept(_ suggestion: Suggestion) -> Bool {
        guard let proxy, let engine, !policy.sensitive else { return false }
        guard proxy.selectedText?.isEmpty != false else { return false }
        pendingUndo = nil
        if suggestion.kind == .grammar { return acceptGrammar(suggestion, in: proxy) }
        if suggestion.kind == .swipe {
            replaceSwipedWord(with: suggestion.text)
            return false
        }
        activeSwipe = nil
        let context = context()
        if let lastResult, lastResult.context != context { return false }
        var text = suggestion.text

        if suggestion.kind == .typed {
            // Garder le mot tel quel : il ne sera plus corrigé.
            text = context.currentWord
            engine.rejectedCorrections.insert(text.lowercased())
        } else {
            // Le mot entier est remplacé, y compris la partie après le curseur.
            let after = proxy.documentContextAfterInput ?? ""
            let tail = after.prefix { $0.isLetter || $0 == "'" || $0 == "-" }
            if !tail.isEmpty { proxy.adjustTextPosition(byCharacterOffset: tail.count) }
            for _ in 0..<(context.currentWord.count + tail.count) { proxy.deleteBackward() }
            proxy.insertText(text)
        }
        if policy.learning {
            engine.learn(text, previous: context.previousWords.last, accepted: true,
                         atSentenceStart: context.isSentenceStart)
        }
        // Pas d'espace après une élision (« j' ») ou un trait d'union.
        let addsSpace = !(text.hasSuffix("'") || text.hasSuffix("’") || text.hasSuffix("-"))
        if addsSpace { proxy.insertText(" ") }
        lastInsertWasSuggestion = addsSpace
        detectLanguage()
        return addsSpace
    }

    /// Faut-il retirer l'espace automatique avant ce signe ?
    /// En français, on garde l'espace avant ? ! : ; (typographie française).
    func removesSpace(before punctuation: String) -> Bool {
        guard lastInsertWasSuggestion else { return false }
        if [".", ",", ")", "…"].contains(punctuation) { return true }
        return state.language != .french && ["?", "!", ":", ";"].contains(punctuation)
    }

    // MARK: Swipe

    func releaseCaches() {
        engine?.releaseCaches()
    }

    /// Insère le mot le plus probable pour le tracé. Un espace est ajouté avant si
    /// le texte précède directement (mots swipés à la suite).
    func insertSwipe(path: [CGPoint], geometry: KeyboardGeometry) -> Bool {
        guard allowsSwipe, let engine, let proxy else { return false }
        let before = proxy.documentContextBeforeInput ?? ""
        let needsSpace = Self.needsSpaceBeforeSwipe(before)
        let context = Tokenizer.context(before: needsSpace ? before + " " : before, language: state.language)
        let words = engine.swipeCandidates(path: path, keyboard: SwipeKeyboard(geometry: geometry),
                                           context: context, language: state.language)
        guard !words.isEmpty else { return false }

        let cased = words.map { word -> String in
            switch state.shift {
            case .capsLock: word.uppercased()
            case .on: Casing.capitalizeFirst(word)
            case .off: word
            }
        }
        if needsSpace { proxy.insertText(" ") }
        proxy.insertText(cased[0])
        if policy.learning {
            engine.learn(cased[0], previous: context.previousWords.last, accepted: false,
                         atSentenceStart: context.isSentenceStart)
        }
        activeSwipe = SwipeInsertion(inserted: cased[0], alternatives: Array(cased.dropFirst()), addedSpace: needsSpace)
        detectLanguage()
        return true
    }

    /// Une alternative touchée remplace le mot swipé.
    private func replaceSwipedWord(with text: String) {
        guard var swipe = activeSwipe, let proxy, text != swipe.inserted,
              proxy.documentContextBeforeInput?.hasSuffix(swipe.inserted) == true else { return }
        for _ in 0..<swipe.inserted.count { proxy.deleteBackward() }
        proxy.insertText(text)
        swipe.alternatives = swipe.alternatives.map { $0 == text ? swipe.inserted : $0 }
        swipe.inserted = text
        activeSwipe = swipe
        if policy.learning { engine?.learn(text, previous: nil, accepted: true, atSentenceStart: false) }
    }

    /// Retour arrière juste après un swipe : efface tout le mot (et l'espace ajouté).
    func deleteSwipedWordIfPossible() -> Bool {
        guard let swipe = activeSwipe, let proxy else { return false }
        activeSwipe = nil
        guard proxy.documentContextBeforeInput?.hasSuffix(swipe.inserted) == true else { return false }
        for _ in 0..<(swipe.inserted.count + (swipe.addedSpace ? 1 : 0)) { proxy.deleteBackward() }
        return true
    }

    /// Pas d'espace en début de champ, après un espace, une parenthèse ouvrante ou une élision.
    static func needsSpaceBeforeSwipe(_ before: String) -> Bool {
        guard let last = before.last, !last.isWhitespace else { return false }
        return !"([{«“'’-/@#".contains(last)
    }

    // MARK: Langue

    private func detectLanguage(_ before: String? = nil) {
        guard let text = before ?? proxy?.documentContextBeforeInput else { return }
        let sample = String(text.suffix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sample.isEmpty, sample != lastLanguageSample else { return }
        lastLanguageSample = sample
        state.assign(\.language, detector.detect(in: sample, current: state.language, among: state.settings.languages))
    }
}

/// Seul le dernier mot peut changer. Aucune réécriture du reste du document.
struct GrammarSample: Equatable {
    let phrase: String
    let word: String
    let ending: String
    let document: UUID?

    init?(_ before: String, document: UUID?) {
        let tail = before.suffix(160)
        let punctuation = " .!?…,"
        let ending = String(tail.reversed().prefix { punctuation.contains($0) }.reversed())
        guard ending.count <= 3 else { return nil }
        let body = tail.dropLast(ending.count)
        let start = body.lastIndex { ".!?…\n".contains($0) }
        if let start, body[start] == ".", body[body.index(after: start)...].first != " " { return nil }
        let phrase = String(body[(start.map { body.index(after: $0) } ?? body.startIndex)...])
            .trimmingCharacters(in: .whitespaces)
        guard phrase.count <= 140, phrase.allSatisfy({ $0.isLetter || " ’'-,".contains($0) }),
              let last = phrase.split(separator: " ").last, last.count < phrase.count,
              last.count <= 18, last.allSatisfy(\.isLetter), last == last.lowercased() else { return nil }
        self.phrase = phrase
        self.word = String(last)
        self.ending = ending
        self.document = document
    }

    private static let regularForms = [
        "parl", "aim", "travaill", "regard", "écout", "arriv", "demand", "rest",
        "trouv", "pens", "habit", "jou", "march", "port", "pass", "chant", "cherch"
    ].map { stem in ["e", "es", "e", "ons", "ez", "ent"].map { stem + $0 } }

    private static let englishForms = [
        "work", "speak", "play", "need", "like", "love", "want", "know", "live", "think", "walk", "read", "write"
    ].map { [$0, $0 + "s", $0] }

    private static let groups: [(subjects: [String], verbs: [[String]])] = [
        (["je", "tu", "il elle on", "nous", "vous", "ils elles"], [
            ["suis","es","est","sommes","êtes","sont"],
            ["ai","as","a","avons","avez","ont"],
            ["vais","vas","va","allons","allez","vont"],
            ["fais","fais","fait","faisons","faites","font"],
            ["peux","peux","peut","pouvons","pouvez","peuvent"],
            ["veux","veux","veut","voulons","voulez","veulent"],
            ["dois","dois","doit","devons","devez","doivent"],
            ["mange","manges","mange","mangeons","mangez","mangent"],
            ["prends","prends","prend","prenons","prenez","prennent"],
            ["viens","viens","vient","venons","venez","viennent"]
        ] + regularForms),
        (["i","he she it","we you they"], [
            ["am","is","are"], ["have","has","have"], ["do","does","do"],
            ["was","was","were"], ["go","goes","go"]
        ] + englishForms),
        (["yo", "tú", "él ella usted", "nosotros nosotras", "vosotros vosotras", "ellos ellas ustedes"], [
            ["soy","eres","es","somos","sois","son"],
            ["estoy","estás","está","estamos","estáis","están"],
            ["tengo","tienes","tiene","tenemos","tenéis","tienen"],
            ["voy","vas","va","vamos","vais","van"],
            ["hago","haces","hace","hacemos","hacéis","hacen"],
            ["puedo","puedes","puede","podemos","podéis","pueden"],
            ["quiero","quieres","quiere","queremos","queréis","quieren"],
            ["vivo","vives","vive","vivimos","vivís","viven"],
            ["pienso","piensas","piensa","pensamos","pensáis","piensan"]
        ] + spanishForms)
    ]

    private static let spanishForms = [
        "habl", "trabaj", "lleg", "mir", "pas", "esper", "necesit", "estudi", "compr", "llam"
    ].map { stem in ["o", "as", "a", "amos", "áis", "an"].map { stem + $0 } }

    /// « Para nosotros es importante » : après une préposition, le pronom n'est pas le sujet.
    private static let spanishPrepositions: Set<String> = [
        "para", "con", "de", "a", "por", "sin", "en", "entre", "sobre", "según", "contra", "hacia"
    ]

    var local: String? {
        let words = phrase.lowercased().split(separator: " ")
        let subject = words[words.count - 2]
        if ["les", "des", "ces", "mes", "tes", "ses", "nos", "vos", "leurs"].contains(subject),
           ["enfant", "ami", "amie", "jour", "heure", "fleur", "livre", "message", "photo",
            "question", "réponse", "personne", "voiture", "maison"].contains(word) {
            return word + "s"
        }
        // « Je vous ai » et « Il nous parle » contiennent un pronom complément.
        if words.count > 2 && (subject == "nous" || subject == "vous"),
           !["et", "mais", "car", "que", "si", "quand", "alors"].contains(words[words.count - 3]) {
            return nil
        }
        if words.count > 2, Self.spanishPrepositions.contains(String(words[words.count - 3])),
           Self.groups[2].subjects.contains(where: { $0.split(separator: " ").contains(subject) }) {
            return nil
        }
        for group in Self.groups {
            guard let index = group.subjects.firstIndex(where: { $0.split(separator: " ").contains(subject) }) else { continue }
            for forms in group.verbs where forms.contains(word) {
                if subject == "je", let first = forms[index].first, "aeiouhé".contains(first) { return nil }
                return forms[index] == word ? nil : forms[index]
            }
        }
        return nil
    }

    func checkedChange(_ response: String, language: Language = .french) -> String? {
        let result = response.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let prefix = phrase.dropLast(word.count)
        guard result.hasPrefix(prefix) else { return nil }
        let change = String(result.dropFirst(prefix.count))
        guard !change.isEmpty, change.count <= 18, change != word,
              change.allSatisfy(\.isLetter), change == change.lowercased(),
              change.prefix(2) == word.prefix(2), abs(change.count - word.count) <= 4 else { return nil }
        // Refuser une substitution lexicale qui partage seulement les premières lettres.
        let stem = word.commonPrefix(with: change)
        let endings: Set<String> = language == .spanish
            ? ["", "s", "n", "o", "a", "os", "as", "e", "es", "en", "an", "amos", "emos", "imos", "áis", "éis", "ís",
               "é", "ó", "aste", "ió", "aron", "ieron", "mos"]
            : ["", "s", "x", "e", "es", "ent", "nt", "t", "ez", "ons", "er",
                                    "é", "ée", "és", "ées", "ais", "ait", "aient", "ions", "iez", "aux", "al"]
        guard endings.contains(String(word.dropFirst(stem.count))),
              endings.contains(String(change.dropFirst(stem.count))) else { return nil }
        return change
    }
}
