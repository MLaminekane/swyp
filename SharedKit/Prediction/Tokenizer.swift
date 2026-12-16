import Foundation

/// Langues prises en charge par les prédictions.
public enum Language: String, CaseIterable, Sendable {
    case french = "fr"
    case english = "en"
    case spanish = "es"

    /// Libellé affiché sur la barre d'espace.
    public var displayName: String {
        switch self {
        case .french: "français"
        case .english: "English"
        case .spanish: "español"
        }
    }

    /// Nom en anglais, pour les consignes données aux modèles.
    public var englishName: String {
        switch self {
        case .french: "French"
        case .english: "English"
        case .spanish: "Spanish"
        }
    }
}

/// Ce que le moteur sait du texte avant le curseur.
public struct TypingContext: Equatable, Sendable {
    /// Au plus deux mots précédents, en minuscules ; « <s> » marque un début de phrase.
    public var previousWords: [String]
    /// Mot en cours de frappe, tel que tapé (vide juste après un espace).
    public var currentWord: String
    /// Le mot en cours (ou le prochain) commence une phrase.
    public var isSentenceStart: Bool

    public init(previousWords: [String], currentWord: String, isSentenceStart: Bool) {
        self.previousWords = previousWords
        self.currentWord = currentWord
        self.isSentenceStart = isSentenceStart
    }
}

/// Minuscules sans accents : « Était » → « etait ». Sert à la recherche par préfixe
/// insensible aux accents. Doit rester identique à `fold()` du script Python.
public enum TextFolding {
    public static func fold(_ text: String) -> String {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
    }
}

/// Découpage en mots. DOIT rester identique à Tools/build_language_models.py,
/// sinon le contexte calculé ici ne correspondra pas aux n-grammes du modèle.
public enum Tokenizer {
    public static let sentenceStart = "<s>"

    public enum Token: Equatable, Sendable {
        case word(String)
        case sentenceEnd    // . ! ? … ou retour à la ligne
        case contextBreak   // virgule, guillemet, chiffre… : le contexte repart de zéro
    }

    static let frenchElisions: Set<String> = [
        "l", "d", "j", "m", "n", "s", "t", "c", "qu", "jusqu", "lorsqu", "puisqu", "quoiqu",
    ]
    static let sentenceEnders: Set<Character> = [".", "!", "?", "…"]
    /// Le clavier ne regarde que la fin du texte : largement assez pour 2 mots de contexte.
    static let contextWindow = 300

    public static func tokens(in text: String, language: Language) -> [Token] {
        let characters = Array(text.replacingOccurrences(of: "’", with: "'"))
        var tokens: [Token] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isLetter {
                // Lettres, reliées par un tiret ou une apostrophe interne, plus une apostrophe finale.
                let start = index
                index += 1
                while true {
                    while index < characters.count, characters[index].isLetter { index += 1 }
                    if index + 1 < characters.count, characters[index] == "-" || characters[index] == "'",
                       characters[index + 1].isLetter {
                        index += 2
                        continue
                    }
                    break
                }
                if index < characters.count, characters[index] == "'" { index += 1 }
                tokens += splitElision(String(characters[start..<index]), language: language).map(Token.word)
            } else if sentenceEnders.contains(character) || character.isNewline {
                while index < characters.count, sentenceEnders.contains(characters[index]) || characters[index].isNewline {
                    index += 1
                }
                tokens.append(.sentenceEnd)
            } else {
                index += 1
                // « ¿ » et « ¡ » ouvrent la phrase : le contexte reste celui d'avant.
                if !character.isWhitespace, character != "¿", character != "¡", tokens.last != .contextBreak { tokens.append(.contextBreak) }
            }
        }
        return tokens
    }

    /// « l'arbre » → « l' » + « arbre » (français uniquement ; « aujourd'hui » reste entier).
    static func splitElision(_ token: String, language: Language) -> [String] {
        guard language == .french, let apostrophe = token.firstIndex(of: "'") else { return [token] }
        let head = token[..<apostrophe]
        let tail = token[token.index(after: apostrophe)...]
        guard frenchElisions.contains(head.lowercased()), !tail.isEmpty else { return [token] }
        return [String(head) + "'"] + splitElision(String(tail), language: language)
    }

    static func isElision(_ word: String, language: Language) -> Bool {
        language == .french && word.hasSuffix("'") && frenchElisions.contains(String(word.dropLast()).lowercased())
    }

    /// Contexte de frappe à partir du texte avant le curseur.
    public static func context(before text: String?, language: Language) -> TypingContext {
        guard let text, !text.isEmpty else {
            return TypingContext(previousWords: [sentenceStart], currentWord: "", isSentenceStart: true)
        }
        let tail = text.suffix(contextWindow)
        let isWholeText = tail.startIndex == text.startIndex
        let window = isWholeText ? text : String(tail)
        var tokens = tokens(in: window, language: language)

        // Mot en cours : le texte se termine sur une lettre (ou une apostrophe hors élision).
        var current = ""
        if let last = window.last, last.isLetter || last == "'" || last == "’",
           case .word(let word)? = tokens.last, !isElision(word, language: language) {
            current = word
            tokens.removeLast()
        }

        var previous: [String] = []
        var atSentenceStart = false
        var index = tokens.count - 1
        scan: while index >= 0 {
            switch tokens[index] {
            case .word(let word):
                if previous.count == 2 { break scan }
                previous.insert(word.lowercased(), at: 0)
            case .sentenceEnd:
                atSentenceStart = true
                break scan
            case .contextBreak:
                break scan
            }
            index -= 1
        }
        // Remonté jusqu'au début du champ sans rien rencontrer : début de phrase.
        if index < 0, isWholeText { atSentenceStart = true }

        let isSentenceStart = atSentenceStart && previous.isEmpty
        if atSentenceStart, previous.count < 2 { previous.insert(sentenceStart, at: 0) }
        return TypingContext(previousWords: previous, currentWord: current, isSentenceStart: isSentenceStart)
    }
}

/// Reprend la casse du mot tapé sur une suggestion.
public enum Casing {
    public static func apply(typed: String, to candidate: String, sentenceStart: Bool) -> String {
        let letters = typed.filter(\.isLetter)
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return candidate.uppercased() }
        if let first = typed.first { return first.isUppercase ? capitalizeFirst(candidate) : candidate }
        return sentenceStart ? capitalizeFirst(candidate) : candidate
    }

    public static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// Distance de Damerau-Levenshtein (insertion, suppression, substitution, inversion).
public enum EditDistance {
    public static func between(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var matrix = Array(repeating: Array(repeating: 0, count: t.count + 1), count: s.count + 1)
        for i in 0...s.count { matrix[i][0] = i }
        for j in 0...t.count { matrix[0][j] = j }
        for i in 1...s.count {
            for j in 1...t.count {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                matrix[i][j] = min(matrix[i - 1][j] + 1, matrix[i][j - 1] + 1, matrix[i - 1][j - 1] + cost)
                if i > 1, j > 1, s[i - 1] == t[j - 2], s[i - 2] == t[j - 1] {
                    matrix[i][j] = min(matrix[i][j], matrix[i - 2][j - 2] + 1)
                }
            }
        }
        return matrix[s.count][t.count]
    }
}
