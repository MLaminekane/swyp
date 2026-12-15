import Foundation

/// Ligne d'une comparaison avant / après.
public struct DiffLine: Equatable, Sendable {
    public enum Kind: Sendable { case same, added, removed }
    public let kind: Kind
    public let text: String
}

public enum CodeDiff {
    /// Au-delà (lignes × lignes), on affiche tout l'ancien puis tout le nouveau, sans calcul.
    static let maximumCells = 400_000

    /// Comparaison ligne à ligne (plus longue sous-séquence commune), comme un diff unifié.
    /// Les espaces en fin de ligne ne comptent pas.
    public static func lines(from old: String, to new: String) -> [DiffLine] {
        let a = split(old), b = split(new)
        guard a.count * b.count <= maximumCells else {
            return a.map { DiffLine(kind: .removed, text: $0) } + b.map { DiffLine(kind: .added, text: $0) }
        }
        let keyA = a.map(normalized), keyB = b.map(normalized)
        // lengths[i][j] : longueur commune entre a[i...] et b[j...].
        var lengths = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lengths[i][j] = keyA[i] == keyB[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var result: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if keyA[i] == keyB[j] {
                result.append(DiffLine(kind: .same, text: b[j]))
                i += 1; j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                result.append(DiffLine(kind: .removed, text: a[i]))
                i += 1
            } else {
                result.append(DiffLine(kind: .added, text: b[j]))
                j += 1
            }
        }
        result += a[i...].map { DiffLine(kind: .removed, text: $0) }
        result += b[j...].map { DiffLine(kind: .added, text: $0) }
        return result
    }

    /// Nombre de lignes ajoutées et retirées.
    public static func summary(_ lines: [DiffLine]) -> (added: Int, removed: Int) {
        (lines.filter { $0.kind == .added }.count, lines.filter { $0.kind == .removed }.count)
    }

    private static func split(_ text: String) -> [String] {
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        return trimmed.isEmpty ? [] : trimmed.components(separatedBy: "\n")
    }

    private static func normalized(_ line: String) -> String {
        var line = Substring(line)
        while let last = line.last, last == " " || last == "\t" || last == "\r" { line = line.dropLast() }
        return String(line)
    }
}

/// Réponse d'une IA découpée en texte et blocs de code (clôtures Markdown ```).
public enum CodeBlocks {
    public enum Segment: Equatable, Sendable {
        case text(String)
        case code(String, language: CodeLanguage?)
    }

    /// Découpe la réponse. Une clôture non refermée (réponse en cours) court jusqu'à la fin.
    public static func segments(of response: String) -> [Segment] {
        var segments: [Segment] = []
        var text: [String] = []
        var code: [String]?
        var language: CodeLanguage?

        func flushText() {
            let joined = text.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.trimmingCharacters(in: .whitespaces).isEmpty { segments.append(.text(joined)) }
            text = []
        }

        for line in response.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let current = code {
                    segments.append(.code(current.joined(separator: "\n"), language: language))
                    code = nil
                } else {
                    flushText()
                    code = []
                    language = CodeLanguage.fromHint(String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces))
                }
            } else if code != nil {
                code?.append(line)
            } else {
                text.append(line)
            }
        }
        if let current = code { segments.append(.code(current.joined(separator: "\n"), language: language)) }
        flushText()
        return segments
    }

    /// Le code seul : blocs ``` mis bout à bout, ou nil s'il n'y en a pas.
    public static func code(in response: String) -> String? {
        let blocks = segments(of: response).compactMap { segment -> String? in
            if case .code(let code, _) = segment { return code }
            return nil
        }
        return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
    }
}
