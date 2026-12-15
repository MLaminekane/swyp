import Foundation

/// Règles d'édition du mode développeur, appliquées au texte tenu par le clavier
/// (`EditableLine`, plusieurs lignes) : paires fermées automatiquement, indentation
/// automatique au retour à la ligne, tabulation et effacement de l'indentation.
public enum CodeEditing {
    /// Indentation : quatre espaces (lisible partout, accepté par tous les langages).
    public static let indentUnit = "    "

    static let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`"]
    static let closers: Set<Character> = [")", "]", "}"]
    static let quotes: Set<Character> = ["\"", "'", "`"]

    // MARK: Frappe

    /// Tape `string` : ferme les parenthèses et guillemets, saute un fermant déjà présent,
    /// entoure une sélection.
    public static func type(_ string: String, in line: inout EditableLine) {
        guard string.count == 1, let character = string.first else {
            line.insert(string)
            return
        }
        let text = Array(line.text)
        let next = line.caret < text.count ? text[line.caret] : nil
        let previous = line.selection.lowerBound > 0 ? text[line.selection.lowerBound - 1] : nil

        if line.hasSelection, let close = pairs[character] {
            // Sélection entourée : « (texte) », le texte reste sélectionné.
            let inner = line.selectedText
            let start = line.selection.lowerBound
            line.insert(String(character) + inner + String(close))
            line.select(from: start + 1, to: start + 1 + inner.count)
            return
        }
        if !line.hasSelection, next == character, closers.contains(character) || quotes.contains(character) {
            line.setCaret(line.caret + 1)
            return
        }
        if let close = pairs[character], !line.hasSelection, shouldPair(character, previous: previous, next: next) {
            line.insert(String(character) + String(close))
            line.setCaret(line.caret - 1)
            return
        }
        line.insert(string)
    }

    /// Paire insérée devant un espace, un fermant, une ponctuation ou la fin ; pas au milieu d'un mot.
    /// Une apostrophe après une lettre (« l'eau ») reste seule.
    static func shouldPair(_ character: Character, previous: Character?, next: Character?) -> Bool {
        if let next, !(next.isWhitespace || closers.contains(next) || ",;:.".contains(next)) { return false }
        if quotes.contains(character), let previous, previous.isLetter || previous.isNumber || previous == character {
            return false
        }
        return true
    }

    /// Paire tapée depuis la barre ({} [] () <>) : curseur au milieu, ou sélection entourée.
    public static func insertPair(_ open: String, _ close: String, in line: inout EditableLine) {
        if line.hasSelection {
            let inner = line.selectedText
            let start = line.selection.lowerBound
            line.insert(open + inner + close)
            line.select(from: start + open.count, to: start + open.count + inner.count)
        } else {
            line.insert(open + close)
            line.setCaret(line.caret - close.count)
        }
    }

    // MARK: Retour à la ligne

    /// Retour : garde l'indentation de la ligne, l'augmente après « { [ ( » (ou « : » en Python).
    /// Entre « { » et « } », le fermant passe sur sa propre ligne.
    public static func newline(in line: inout EditableLine, language: CodeLanguage) {
        if line.hasSelection { line.insert("") }
        let text = Array(line.text)
        let caret = line.caret
        let indentation = currentIndentation(text, caret: caret)
        let before = text[..<caret].last { !$0.isWhitespace || $0 == "\n" }
        let after = caret < text.count ? text[caret] : nil
        let opens = before.map { "{[(".contains($0) || (language.opensBlockWithColon && $0 == ":") } ?? false

        if opens, let before, let after, pairs[before] == after {
            line.insert("\n" + indentation + indentUnit + "\n" + indentation)
            line.setCaret(caret + 1 + indentation.count + indentUnit.count)
        } else {
            line.insert("\n" + indentation + (opens ? indentUnit : ""))
        }
    }

    /// Espaces et tabulations en début de la ligne du curseur (jusqu'au curseur).
    static func currentIndentation(_ text: [Character], caret: Int) -> String {
        var start = caret
        while start > 0, text[start - 1] != "\n" { start -= 1 }
        var end = start
        while end < caret, text[end] == " " || text[end] == "\t" { end += 1 }
        return String(text[start..<end])
    }

    // MARK: Tabulation et effacement

    /// Tab : insère une indentation, ou décale toutes les lignes d'une sélection sur plusieurs lignes.
    public static func tab(in line: inout EditableLine) {
        guard line.hasSelection, line.selectedText.contains("\n") else {
            line.insert(indentUnit)
            return
        }
        let text = Array(line.text)
        var start = line.selection.lowerBound
        while start > 0, text[start - 1] != "\n" { start -= 1 }
        let end = line.selection.upperBound
        let indented = String(text[start..<end]).components(separatedBy: "\n")
            .map { $0.isEmpty ? $0 : indentUnit + $0 }
            .joined(separator: "\n")
        line.select(from: start, to: end)
        line.insert(indented)
        line.select(from: start, to: start + indented.count)
    }

    /// ⌫ : efface une paire vide « () » d'un coup, ou un niveau d'indentation en début de ligne.
    public static func deleteBackward(in line: inout EditableLine) {
        guard !line.hasSelection, line.caret > 0 else {
            line.deleteBackward()
            return
        }
        let text = Array(line.text)
        let caret = line.caret
        let previous = text[caret - 1]
        if caret < text.count, let close = pairs[previous], text[caret] == close {
            line.select(from: caret - 1, to: caret + 1)
            line.insert("")
            return
        }
        let indentation = currentIndentation(text, caret: caret)
        var lineStart = caret
        while lineStart > 0, text[lineStart - 1] != "\n" { lineStart -= 1 }
        if !indentation.isEmpty, lineStart + indentation.count == caret, !indentation.contains("\t") {
            let width = (indentation.count - 1) % indentUnit.count + 1
            line.select(from: caret - width, to: caret)
            line.insert("")
            return
        }
        line.deleteBackward()
    }

    // MARK: Curseur

    /// Déplacement vertical (trackpad) : même colonne sur la ligne voisine, ramenée à sa longueur.
    public static func moveCaret(lines: Int, in line: inout EditableLine) {
        guard lines != 0 else { return }
        let text = Array(line.text)
        var position = lines < 0 ? line.selection.lowerBound : line.selection.upperBound
        var lineStart = position
        while lineStart > 0, text[lineStart - 1] != "\n" { lineStart -= 1 }
        let column = position - lineStart
        for _ in 0..<abs(lines) {
            if lines < 0 {
                guard lineStart > 0 else { position = 0; break }
                let previousEnd = lineStart - 1
                var previousStart = previousEnd
                while previousStart > 0, text[previousStart - 1] != "\n" { previousStart -= 1 }
                position = min(previousStart + column, previousEnd)
                lineStart = previousStart
            } else {
                var lineEnd = position
                while lineEnd < text.count, text[lineEnd] != "\n" { lineEnd += 1 }
                guard lineEnd < text.count else { position = text.count; break }
                let nextStart = lineEnd + 1
                var nextEnd = nextStart
                while nextEnd < text.count, text[nextEnd] != "\n" { nextEnd += 1 }
                position = min(nextStart + column, nextEnd)
                lineStart = nextStart
            }
        }
        line.setCaret(position)
    }
}
