import Foundation

/// Morceau de code coloré : plage en UTF-16 (NSRange, pour NSAttributedString) et nature.
public struct SyntaxToken: Equatable, Sendable {
    public enum Kind: Sendable { case keyword, string, comment, number, type, function }
    public let range: NSRange
    public let kind: Kind
}

/// Coloration simple et rapide, en un seul passage : commentaires, chaînes, nombres,
/// mots-clés, types (Majuscule) et appels de fonction. Pas d'analyse complète :
/// l'objectif est un aperçu lisible pendant la frappe, sans latence.
public enum SyntaxHighlighter {
    /// Au-delà, on ne colore pas (le texte reste lisible, la frappe reste instantanée).
    public static let maximumLength = 30_000

    public static func tokens(in text: String, language: CodeLanguage) -> [SyntaxToken] {
        let source = text as NSString
        let length = source.length
        guard length > 0, length <= maximumLength, language != .plain else { return [] }
        let units = Array(text.utf16)
        let keywords = language.keywords
        let lineComment = language.lineComment.map { Array($0.utf16) }
        let block = language.blockComment.map { (Array($0.open.utf16), Array($0.close.utf16)) }
        var tokens: [SyntaxToken] = []
        var index = 0

        func starts(with pattern: [UInt16], at position: Int) -> Bool {
            guard position + pattern.count <= length else { return false }
            for offset in 0..<pattern.count where units[position + offset] != pattern[offset] { return false }
            return true
        }

        while index < length {
            let unit = units[index]

            // Commentaires.
            if let block, starts(with: block.0, at: index) {
                var end = index + block.0.count
                while end < length, !starts(with: block.1, at: end) { end += 1 }
                end = min(length, end + block.1.count)
                tokens.append(SyntaxToken(range: NSRange(location: index, length: end - index), kind: .comment))
                index = end
                continue
            }
            if let lineComment, starts(with: lineComment, at: index),
               // « # » d'un shell en plein mot (${#x}) ou d'une couleur CSS n'ouvre pas de commentaire.
               index == 0 || !isIdentifier(units[index - 1]) {
                var end = index
                while end < length, units[end] != newline { end += 1 }
                tokens.append(SyntaxToken(range: NSRange(location: index, length: end - index), kind: .comment))
                index = end
                continue
            }

            // Chaînes : "…", '…' et `…` (ce dernier sur plusieurs lignes).
            if unit == doubleQuote || unit == backtick || (unit == singleQuote && allowsSingleQuotes(language)) {
                var end = index + 1
                while end < length {
                    let current = units[end]
                    if current == backslash { end += 2; continue }
                    if current == unit { end += 1; break }
                    if current == newline, unit != backtick { break }
                    end += 1
                }
                end = min(end, length)
                tokens.append(SyntaxToken(range: NSRange(location: index, length: end - index), kind: .string))
                index = end
                continue
            }

            // Nombres (hors identifiants : « x2 » n'en contient pas).
            if isDigit(unit), index == 0 || !isIdentifier(units[index - 1]) {
                var end = index + 1
                while end < length, isIdentifier(units[end]) || units[end] == dot { end += 1 }
                tokens.append(SyntaxToken(range: NSRange(location: index, length: end - index), kind: .number))
                index = end
                continue
            }

            // Identifiants : mot-clé, type ou appel de fonction.
            if isIdentifierStart(unit) {
                var end = index + 1
                while end < length, isIdentifier(units[end]) { end += 1 }
                let range = NSRange(location: index, length: end - index)
                let word = source.substring(with: range)
                let lookup = language.caseInsensitiveKeywords ? word.lowercased() : word
                var next = end
                while next < length, units[next] == space { next += 1 }
                if keywords.contains(lookup) {
                    tokens.append(SyntaxToken(range: range, kind: .keyword))
                } else if next < length, units[next] == openParen {
                    tokens.append(SyntaxToken(range: range, kind: .function))
                } else if isUppercase(unit), language != .sql {
                    tokens.append(SyntaxToken(range: range, kind: .type))
                }
                index = end
                continue
            }
            index += 1
        }
        return tokens
    }

    /// En Rust, « 'a » est une durée de vie, pas une chaîne ; en texte libre, une apostrophe.
    private static func allowsSingleQuotes(_ language: CodeLanguage) -> Bool {
        language != .rust && language != .html
    }

    private static let newline = UInt16(UInt8(ascii: "\n"))
    private static let doubleQuote = UInt16(UInt8(ascii: "\""))
    private static let singleQuote = UInt16(UInt8(ascii: "'"))
    private static let backtick = UInt16(UInt8(ascii: "`"))
    private static let backslash = UInt16(UInt8(ascii: "\\"))
    private static let dot = UInt16(UInt8(ascii: "."))
    private static let space = UInt16(UInt8(ascii: " "))
    private static let openParen = UInt16(UInt8(ascii: "("))

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }
    private static func isUppercase(_ unit: UInt16) -> Bool { unit >= 65 && unit <= 90 }
    private static func isIdentifierStart(_ unit: UInt16) -> Bool {
        (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 95 || unit == 36 || unit == 64
    }
    private static func isIdentifier(_ unit: UInt16) -> Bool { isIdentifierStart(unit) || isDigit(unit) }
}
