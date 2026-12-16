import UIKit
import NaturalLanguage

/// Vérification orthographique (abstraite pour pouvoir tester sans UITextChecker).
@MainActor
public protocol SpellChecking: AnyObject {
    func isValid(_ word: String, language: Language) -> Bool
    func guesses(for word: String, language: Language) -> [String]
}

/// Correcteur du système. `UITextChecker` est réservé au main actor en Swift 6 :
/// les résultats sont mis en cache pour que chaque mot ne soit vérifié qu'une fois.
@MainActor
public final class SystemSpellChecker: SpellChecking {
    private lazy var checker = UITextChecker()
    private var validity: [String: Bool] = [:]
    private var guessCache: [String: [String]] = [:]
    private var languageCodes: [Language: String?] = [:]

    public init() {}

    private func code(for language: Language) -> String? {
        if let cached = languageCodes[language] { return cached }
        let code = UITextChecker.availableLanguages.first { $0.hasPrefix(language.rawValue) }
        languageCodes[language] = .some(code)
        return code
    }

    public func isValid(_ word: String, language: Language) -> Bool {
        guard let code = code(for: language) else { return false } // Aucun mot validé ni proposé par ce dictionnaire.
        let key = language.rawValue + ":" + word
        if let cached = validity[key] { return cached }
        let range = checker.rangeOfMisspelledWord(
            in: word, range: NSRange(location: 0, length: (word as NSString).length),
            startingAt: 0, wrap: false, language: code
        )
        let valid = range.location == NSNotFound
        trim(&validity)
        validity[key] = valid
        return valid
    }

    public func guesses(for word: String, language: Language) -> [String] {
        guard let code = code(for: language) else { return [] }
        let key = language.rawValue + ":" + word
        if let cached = guessCache[key] { return cached }
        let result = checker.guesses(
            forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: code
        ) ?? []
        trim(&guessCache)
        guessCache[key] = result
        return result
    }

    private var warmed: Set<Language> = []

    /// Le premier appel à UITextChecker pour une langue charge son dictionnaire (50 à 200 ms
    /// mesurés) : fait d'avance, hors frappe, pour que la première faute ne fige pas la barre.
    public func warmUp(_ language: Language) {
        guard !warmed.contains(language), let code = code(for: language) else { return }
        warmed.insert(language)
        let word = "swypz"
        _ = checker.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length),
                            in: word, language: code)
    }

    func releaseCaches() {
        validity.removeAll()
        guessCache.removeAll()
    }

    private func trim<Value>(_ cache: inout [String: Value]) {
        if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
    }
}

/// Détection de la langue en cours de frappe, parmi les langues actives.
/// Biaisée vers la langue actuelle pour ne pas basculer sur un mot isolé.
public final class LanguageDetector {
    private lazy var recognizer = NLLanguageRecognizer()

    public init() {}

    /// Deux indices nets dans les trois derniers mots permettent de changer de langue
    /// au milieu d’un message. Les mots partagés, prénoms et sigles restent neutres.
    private static let commonWords: [Language: Set<String>] = [.french: french, .english: english, .spanish: spanish]
    private static let french: Set<String> = [
        "je", "tu", "vous", "nous", "ils", "elle", "elles", "suis", "es", "est", "sont", "pas",
        "bonjour", "salut", "merci", "beaucoup", "demain", "avec", "pour", "dans", "une", "les",
        "que", "quoi", "comment", "ça", "va", "très", "bien", "peux", "veux", "faire", "mon", "mes"
    ]
    private static let english: Set<String> = [
        "i", "you", "we", "they", "he", "she", "am", "is", "are", "the", "this", "that", "it",
        "hello", "hi", "thanks", "thank", "tomorrow", "with", "for", "and", "your", "my", "how",
        "can", "could", "would", "will", "want", "have", "please", "what", "where", "very", "good"
    ]

    private static let spanish: Set<String> = [
        "yo", "tú", "él", "ella", "ellos", "nosotros", "usted", "ustedes", "soy", "eres", "es", "está", "estoy",
        "estás", "son", "hola", "gracias", "buenos", "buenas", "mañana", "con", "para", "por", "una", "los", "las",
        "el", "que", "qué", "cómo", "muy", "bien", "puedo", "puedes", "quiero", "quieres", "hacer", "mi", "y",
        "pero", "porque", "tengo", "tienes", "no", "del", "favor"
    ]

    public func detect(in text: String, current: Language, among languages: [Language] = [.french, .english]) -> Language {
        guard languages.count > 1 else { return languages.first ?? current }
        let sentence = text.suffix(160).split(whereSeparator: { ".!?…".contains($0) || $0.isNewline }).last
        guard let sentence else { return current }
        let words = sentence.split(whereSeparator: { !$0.isLetter }).suffix(6).map { $0.lowercased() }
        guard words.count >= 2 else { return current }
        let votes = words.suffix(3).compactMap { word -> Language? in
            // Un mot commun à deux langues actives (« es », « que ») ne départage rien.
            let matches = languages.filter { Self.commonWords[$0]?.contains(word) == true }
            return matches.count == 1 ? matches[0] : nil
        }
        if votes.count >= 2, votes.last == votes.dropLast().last { return votes.last ?? current }
        guard words.count >= 3, votes.count < 2, votes.last != current else { return current }
        let sample = words.joined(separator: " ")
        recognizer.reset()
        recognizer.languageConstraints = languages.map(\.natural)
        let share = 0.4 / Double(max(languages.count - 1, 1))
        recognizer.languageHints = Dictionary(languages.map { ($0.natural, $0 == current ? 0.6 : share) },
                                              uniquingKeysWith: max)
        recognizer.processString(sample)
        let hypotheses = recognizer.languageHypotheses(withMaximum: languages.count)
        guard let (best, probability) = hypotheses.max(by: { $0.value < $1.value }), probability >= 0.8 else {
            return current
        }
        return languages.first { $0.natural == best } ?? current
    }
}

extension Language {
    /// Équivalent dans NaturalLanguage.
    public var natural: NLLanguage { NLLanguage(rawValue: rawValue) }
}
