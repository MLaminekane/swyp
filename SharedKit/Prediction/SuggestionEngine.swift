import Foundation

/// Une suggestion de la barre.
public struct Suggestion: Equatable, Sendable {
    public enum Kind: Sendable {
        case typed        // le mot tel que tapé
        case completion   // fin du mot en cours
        case correction   // orthographe ou accents
        case grammar      // correction volontaire du dernier mot
        case prediction   // mot suivant
        case shortcut     // remplacement de texte (Réglages iOS › Remplacement)
        case swipe        // mot reconnu d'un tracé, ou une de ses alternatives
        case snippet      // snippet dont le raccourci est en cours de frappe (« ;ad »)
    }

    public let text: String
    public let kind: Kind
    /// Sera appliquée automatiquement à l'espace (affichée en gras).
    public let isAutocorrection: Bool
    /// Identifiant de l'objet proposé (snippet), nil pour un mot.
    public let reference: String?

    public init(text: String, kind: Kind, isAutocorrection: Bool = false, reference: String? = nil) {
        self.text = text
        self.kind = kind
        self.isAutocorrection = isAutocorrection
        self.reference = reference
    }
}

public struct SuggestionResult: Equatable, Sendable {
    public let context: TypingContext
    public let language: Language
    /// Dans l'ordre d'affichage (au plus 3).
    public let suggestions: [Suggestion]
    public let autocorrection: Suggestion?
}

/// Une autocorrection appliquée, pour pouvoir l'annuler au retour arrière suivant.
public struct AutocorrectionRecord: Equatable, Sendable {
    public let original: String
    public let replacement: String
    public let separator: String

    public init(original: String, replacement: String, separator: String) {
        self.original = original
        self.replacement = replacement
        self.separator = separator
    }

    /// Vrai si le texte se termine encore exactement par la correction.
    public func canUndo(before text: String?) -> Bool {
        text?.hasSuffix(replacement + separator) == true
    }

    public var charactersToDelete: Int { replacement.count + separator.count }

    /// Texte remis : le mot tapé (l'espace est retiré, la ponctuation gardée).
    public var restoredText: String {
        separator.allSatisfy(\.isWhitespace) ? original : original + separator
    }
}

/// Moteur de suggestions et d'autocorrection.
/// Combine le modèle n-gramme (repli « stupid backoff » trigramme → bigramme → unigramme),
/// l'apprentissage personnel, le correcteur du système et le lexique iOS (contacts, raccourcis).
@MainActor
public final class SuggestionEngine {
    public var personal: PersonalLexicon?
    /// Raccourcis iOS : saisie en minuscules → texte de remplacement.
    public var shortcuts: [String: String] = [:]
    /// Prénoms et noms des contacts, en minuscules (jamais corrigés).
    public var contactNames: Set<String> = []
    /// Mots que l'utilisateur a gardés malgré une correction (session en cours).
    public var rejectedCorrections: Set<String> = []

    /// Langues actives : les mots courants des autres langues ne sont pas « corrigés ».
    public var languages: [Language] = [.french, .english]
    private func others(than language: Language) -> [Language] { languages.filter { $0 != language } }

    private let spellChecker: SpellChecking
    private let modelProvider: (Language) -> NGramModel?
    private var models: [Language: NGramModel?] = [:]
    private var elisions: [SwipeWord]?

    /// Taille du vocabulaire du swipe (les mots les plus fréquents).
    static let swipeVocabularySize = 25_000

    private enum Weight {
        static let bigram = 0.4
        static let unigram = 0.16
        static let personalBigram = 0.5
        static let personalUnigram = 0.02
        static let farCorrection = 0.1
        static let secondarySwipe = 0.025
    }

    public init(personal: PersonalLexicon?, spellChecker: SpellChecking,
                modelProvider: @escaping (Language) -> NGramModel? = NGramModel.bundled) {
        self.personal = personal
        self.spellChecker = spellChecker
        self.modelProvider = modelProvider
    }

    /// Modèle d'une langue, chargé à la première demande.
    public func model(for language: Language) -> NGramModel? {
        if let cached = models[language] { return cached }
        let loaded = modelProvider(language)
        models[language] = .some(loaded)
        return loaded
    }

    // MARK: Barre de suggestions

    public func suggestions(for context: TypingContext, language: Language, autocorrect: Bool, limit: Int = 3) -> SuggestionResult {
        let typed = context.currentWord

        guard !typed.isEmpty else {
            // Après un espace : mots suivants probables, le meilleur au milieu.
            let predicted = rankedCandidates(context: context, language: language, foldedPrefix: nil, limit: limit)
                .prefix(limit)
                .map { Suggestion(text: Casing.apply(typed: "", to: $0.display, sentenceStart: context.isSentenceStart), kind: .prediction) }
            return SuggestionResult(context: context, language: language,
                                    suggestions: centerFirst(Array(predicted)), autocorrection: nil)
        }

        let lower = typed.lowercased()
        let correction = autocorrect ? autocorrection(for: context, language: language) : nil
        var pool: [Suggestion] = []
        if let correction { pool.append(correction) }
        pool += rankedCandidates(context: context, language: language, foldedPrefix: TextFolding.fold(typed), limit: 8)
            .map { Suggestion(text: Casing.apply(typed: typed, to: $0.display, sentenceStart: context.isSentenceStart), kind: .completion) }
        if correction == nil, (3...40).contains(typed.count), !isKnownWord(typed, language: language) {
            pool += spellChecker.guesses(for: typed, language: language).prefix(3)
                .map { Suggestion(text: Casing.apply(typed: typed, to: $0, sentenceStart: false), kind: .correction) }
        }

        // Le mot tapé à gauche, la meilleure proposition au milieu.
        var ordered = [Suggestion(text: typed, kind: .typed)]
        var seen: Set<String> = [lower]
        for suggestion in pool where ordered.count < limit && seen.insert(suggestion.text.lowercased()).inserted {
            ordered.append(suggestion)
        }
        return SuggestionResult(context: context, language: language, suggestions: ordered, autocorrection: correction)
    }

    /// [1er, 2e, 3e] → [2e, 1er, 3e] : la meilleure prédiction au centre.
    private func centerFirst(_ items: [Suggestion]) -> [Suggestion] {
        guard items.count >= 2 else { return items }
        var result = items
        result.swapAt(0, 1)
        return result
    }

    // MARK: Autocorrection

    /// Correction à appliquer au mot en cours, ou nil s'il faut le laisser tel quel.
    public func autocorrection(for context: TypingContext, language: Language) -> Suggestion? {
        let typed = context.currentWord
        let lower = typed.lowercased()
        guard (2...40).contains(typed.count), !rejectedCorrections.contains(lower) else { return nil }

        // 1. Remplacements de texte définis dans iOS.
        if let expansion = shortcuts[lower], expansion != typed {
            return Suggestion(text: expansion, kind: .shortcut, isAutocorrection: true)
        }

        // On ne touche ni aux sigles (« SNCF »), ni aux mots avec chiffres ou symboles.
        let letters = typed.filter(\.isLetter)
        guard typed.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }),
              !letters.dropFirst().contains(where: \.isUppercase),
              typed.first?.isUppercase != true || context.isSentenceStart else { return nil }

        // Les corpus contiennent aussi des variantes sans accent très rares.
        // Ne les remplacer que si la forme accentuée domine nettement.
        guard !contactNames.contains(lower), personal?.entry(for: lower)?.isKnown != true else { return nil }
        let model = model(for: language)
        let known = model?.entry(for: lower)
        let folded = TextFolding.fold(typed)
        if let known, known.count >= 25 {
            // « mas » (mais, littéraire) existe, mais on veut presque toujours « más ».
            guard language == .spanish, lower == folded,
                  let variant = model?.variants(folded: folded).first, variant.count >= 100 * known.count else { return nil }
        }
        if isCommonElsewhere(lower, than: language) { return nil }

        if language != .english, lower == folded, typed.count > 2 || lower == "ca",
           let variants = model?.variants(folded: folded), let variant = variants.first,
           variant.lower != lower, variant.count >= 10,
           variant.count >= 50 * (known?.count ?? 0) || isSpanishTypo(typed, count: known?.count ?? 0, variant: variant, language: language),
           variant.count >= 3 * (variants.dropFirst().first?.count ?? 0) {
            return Suggestion(text: Casing.apply(typed: typed, to: variant.word, sentenceStart: false),
                              kind: .correction, isAutocorrection: true)
        }
        if known != nil { return nil }

        // 4. Mot valide pour le dictionnaire du système (nom rare, conjugaison…) : on le garde.
        guard typed.count >= 4, !spellChecker.isValid(typed, language: language),
              !others(than: language).contains(where: { spellChecker.isValid(typed, language: $0) }) else { return nil }

        // 5. Faute de frappe : meilleure proposition du système, classée par le modèle.
        var best: (text: String, score: Double)?
        var runnerUp = 0.0
        var seen: Set<String> = [lower]
        for guess in spellChecker.guesses(for: typed, language: language).prefix(8) {
            guard seen.insert(guess.lowercased()).inserted, guess.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { continue }
            let distance = EditDistance.between(lower, guess.lowercased())
            guard distance == 1 || (distance == 2 && typed.count >= 7) else { continue }
            let probability = score(of: guess.lowercased(), in: context, language: language)
            guard probability > 0 else { continue }   // inconnu du modèle : on suggère sans corriger
            let weighted = probability * (distance <= 1 ? 1 : Weight.farCorrection)
            if weighted > (best?.score ?? 0) {
                runnerUp = best?.score ?? 0
                best = (guess, weighted)
            } else {
                runnerUp = max(runnerUp, weighted)
            }
        }
        // Une faute ambiguë reste un choix dans la barre, jamais un remplacement forcé.
        guard let best, best.score >= 1.8 * runnerUp, best.score >= 1e-6 else { return nil }
        return Suggestion(text: Casing.apply(typed: typed, to: best.text, sentenceStart: false),
                          kind: .correction, isAutocorrection: true)
    }

    /// « entro » et « entró » existent tous les deux, « adios » non : quand le corpus hésite,
    /// le correcteur du système dit si la forme sans accent est un vrai mot espagnol.
    private func isSpanishTypo(_ typed: String, count: Int, variant: WordEntry, language: Language) -> Bool {
        language == .spanish && variant.count >= 5 * count && !spellChecker.isValid(typed, language: .spanish)
    }

    /// Mot connu de nos lexiques ou du dictionnaire du système.
    public func isKnownWord(_ word: String, language: Language) -> Bool {
        isKnownInLexicons(word.lowercased(), language: language) || spellChecker.isValid(word, language: language)
    }

    private func isKnownInLexicons(_ lower: String, language: Language) -> Bool {
        if contactNames.contains(lower) { return true }
        if personal?.entry(for: lower)?.isKnown == true { return true }
        if model(for: language)?.entry(for: lower) != nil { return true }
        return isCommonElsewhere(lower, than: language)
    }

    /// Mot courant d'une autre langue active (« weekend », « merci ») : on évite de le « corriger ».
    private func isCommonElsewhere(_ lower: String, than language: Language) -> Bool {
        others(than: language).contains { (model(for: $0)?.entry(for: lower)?.count ?? 0) >= 50 }
    }

    // MARK: Swipe

    /// Seuls les mots compatibles avec les deux extrémités ont besoin d’un chemin.
    public func swipeCandidates(path: [CGPoint], keyboard: SwipeKeyboard, context: TypingContext,
                                language: Language, limit: Int = 4) -> [String] {
        guard path.count >= 2, let model = model(for: language), limit > 0 else { return [] }
        let trace = SwipeGeometry.denoise(path, unit: keyboard.keyWidth)
        guard let start = trace.first, let end = trace.last else { return [] }
        var initials = Set(keyboard.nearestKeys(to: start, limit: 3).map { TextFolding.fold(String($0)) })
        var endings = TextFolding.fold(String(keyboard.nearestKeys(to: end, limit: 3)))
        if initials.contains("o") { initials.insert("œ") }
        if initials.contains("a") { initials.insert("æ") }
        if endings.contains("e") { endings += "œæ" }
        var words = initials.flatMap { model.swipeWords(initial: $0, endings: endings, rankLimit: Self.swipeVocabularySize) }
        // Au début d’une phrase, la langue du clavier peut encore être celle du
        // message précédent. Garder une préférence pour la langue courante.
        if context.isSentenceStart {
            for other in others(than: language).compactMap({ self.model(for: $0) }) {
                for initial in initials {
                    for word in other.swipeWords(initial: initial, endings: endings, rankLimit: 3000) {
                        words.append(SwipeWord(text: word.text, frequency: word.frequency * Weight.secondarySwipe))
                    }
                }
            }
        }
        let total = Double(model.totalCount)
        if language == .french {
            if elisions == nil {
                elisions = model.elisionPairs(limit: 150).map { SwipeWord(text: $0.text, frequency: Double($0.count) / total) }
            }
            for word in elisions ?? [] where initials.contains(String(word.text.prefix(1))) {
                if let last = TextFolding.fold(String(word.text.suffix(1))).last, endings.contains(last) { words.append(word) }
            }
        }
        if let personal {
            for initial in initials {
                for entry in personal.completions(foldedPrefix: initial, limit: 100) {
                    words.append(SwipeWord(text: entry.word, frequency: Double(entry.count) / total))
                }
            }
        }
        let index = SwipeIndex(words: words, keyboard: keyboard)
        return index.candidates(for: trace, limit: limit) { score(of: $0, in: context, language: language) }
            .map(\.text)
    }

    /// Précharge le dictionnaire système d'une langue (voir `SystemSpellChecker.warmUp`).
    public func warmUpSpellChecker(_ language: Language) {
        (spellChecker as? SystemSpellChecker)?.warmUp(language)
    }

    public func releaseCaches() {
        models.removeAll()
        elisions = nil
        (spellChecker as? SystemSpellChecker)?.releaseCaches()
    }

    // MARK: Apprentissage

    /// Mémorise un mot validé par l'utilisateur.
    public func learn(_ word: String, previous: String?, accepted: Bool, atSentenceStart: Bool) {
        personal?.record(word, previous: previous, accepted: accepted, display: atSentenceStart ? nil : word)
    }

    // MARK: Classement

    private struct Candidate {
        var display: String
        var score: Double
    }

    /// Candidats classés par probabilité dans le contexte ; `foldedPrefix` nil = mot suivant.
    private func rankedCandidates(context: TypingContext, language: Language, foldedPrefix: String?, limit: Int) -> [Candidate] {
        var base: [String: Candidate] = [:]
        let prefix = foldedPrefix ?? ""
        let last = context.previousWords.last
        let beforeLast = context.previousWords.count >= 2 ? context.previousWords[context.previousWords.count - 2] : nil

        func keepBest(_ lower: String, _ display: String, _ score: Double) {
            if score > (base[lower]?.score ?? 0) { base[lower] = Candidate(display: display, score: score) }
        }

        if let model = model(for: language) {
            let e2 = last.flatMap(model.entry(for:))
            let e1 = beforeLast.flatMap(model.entry(for:))
            if let e1, let e2 {
                let next = model.successors(of: e1.id, e2.id, foldedPrefix: prefix, limit: 12)
                let total = Double(max(model.bigramCount(e1.id, e2.id), next.reduce(0) { $0 + $1.count }, 1))
                for (entry, count) in next { keepBest(entry.lower, entry.word, Double(count) / total) }
            }
            if let e2 {
                for (entry, count) in model.successors(of: e2.id, foldedPrefix: prefix, limit: 12) {
                    keepBest(entry.lower, entry.word, Weight.bigram * Double(count) / Double(max(e2.count, 1)))
                }
            }
            if foldedPrefix != nil {
                for entry in model.completions(foldedPrefix: prefix, limit: 12) {
                    keepBest(entry.lower, entry.word, Weight.unigram * Double(entry.count) / Double(model.totalCount))
                }
            }
        }

        // L'apprentissage s'ajoute au modèle : vos mots et enchaînements remontent.
        if let personal {
            let now = Date().timeIntervalSince1970
            if let last {
                let previousCount = personal.entry(for: last)?.count ?? 0
                for (entry, count) in personal.successors(of: last, foldedPrefix: prefix, limit: 8) {
                    // Lisser les associations isolées, notamment au début de phrase.
                    let support = Double(count) / Double(max(previousCount, count) + 3)
                    let bonus = Weight.personalBigram * support * entry.preference(at: now)
                    add(entry, bonus, to: &base)
                }
            }
            if foldedPrefix != nil {
                for entry in personal.completions(foldedPrefix: prefix, limit: 8) {
                    add(entry, Weight.personalUnigram * min(1, Double(entry.count) / 10) * entry.preference(at: now), to: &base)
                }
            }
        }

        return base.values
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.display < $1.display }
            .prefix(limit)
            .map { $0 }
    }

    private func add(_ entry: PersonalEntry, _ bonus: Double, to table: inout [String: Candidate]) {
        if var existing = table[entry.lower] {
            existing.score += bonus
            table[entry.lower] = existing
        } else {
            table[entry.lower] = Candidate(display: entry.word, score: bonus)
        }
    }

    /// Probabilité d'un mot dans son contexte (0 s'il est inconnu).
    private func score(of lower: String, in context: TypingContext, language: Language) -> Double {
        guard let model = model(for: language) else { return 0 }
        guard let entry = model.entry(for: lower) else {
            // Proposition en plusieurs mots (« j'ai ») : connue si chaque mot l'est.
            let words = Tokenizer.tokens(in: lower, language: language).compactMap { token -> String? in
                if case .word(let word) = token { word } else { nil }
            }
            guard words.count > 1, let lastWord = words.last,
                  words.allSatisfy({ model.entry(for: $0) != nil }),
                  let lastEntry = model.entry(for: lastWord) else {
                return personal?.entry(for: lower)?.isKnown == true ? Weight.personalUnigram : 0
            }
            return Weight.unigram * Double(lastEntry.count) / Double(model.totalCount)
        }
        var result = Weight.unigram * Double(entry.count) / Double(model.totalCount)
        let previous = context.previousWords
        if let last = previous.last, let e2 = model.entry(for: last) {
            let bigram = model.bigramCount(e2.id, entry.id)
            if bigram > 0 { result = max(result, Weight.bigram * Double(bigram) / Double(max(e2.count, 1))) }
            if previous.count >= 2, let e1 = model.entry(for: previous[previous.count - 2]) {
                let trigram = model.trigramCount(e1.id, e2.id, entry.id)
                if trigram > 0 {
                    result = max(result, Double(trigram) / Double(max(model.bigramCount(e1.id, e2.id), trigram)))
                }
            }
        }
        return result
    }
}
