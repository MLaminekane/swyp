import Foundation

/// Équivalent indépendant d'UIKit de `UITextAutocapitalizationType`, pour pouvoir tester.
public enum AutocapitalizationMode: Sendable {
    case none, words, sentences, allCharacters
}

/// Règles de frappe pures (sans UIKit), testées unitairement.
/// Elles ne voient que le texte avant le curseur, comme l'extension.
public enum TextRules {
    static let sentenceTerminators: Set<Character> = [".", "!", "?", "…"]
    static let closingCharacters: Set<Character> = [")", "]", "}", "\"", "'", "’", "»", "”"]

    /// Faut-il activer Maj automatiquement pour le prochain caractère ?
    public static func shouldAutoCapitalize(before text: String?, mode: AutocapitalizationMode) -> Bool {
        switch mode {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            guard let last = text?.last else { return true }
            return last.isWhitespace
        case .sentences:
            // documentContextBeforeInput vaut nil en début de champ.
            guard let text, let last = text.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let previous = trimmed.last else { return true }   // que des espaces
            return sentenceTerminators.contains(previous) || previous.isNewline
        }
    }

    /// Double espace → « . » : vrai si le texte finit par « mot␣ ».
    public static func shouldConvertDoubleSpace(before text: String?) -> Bool {
        guard let text, text.hasSuffix(" "), let previous = text.dropLast().last else { return false }
        return previous.isLetter || previous.isNumber || closingCharacters.contains(previous)
    }

    /// Nombre de caractères à effacer pour supprimer le mot précédent
    /// (espaces de fin + le mot, ou un seul signe de ponctuation). Toujours au moins 1.
    public static func wordDeletionLength(before text: String?) -> Int {
        guard let text, !text.isEmpty else { return 1 }
        let reversed = Array(text.reversed())
        var index = 0
        while index < reversed.count, reversed[index].isWhitespace { index += 1 }
        if index < reversed.count, isWordCharacter(reversed[index]) {
            while index < reversed.count, isWordCharacter(reversed[index]) { index += 1 }
        } else if index < reversed.count {
            index += 1
        }
        return max(index, 1)
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
