import Testing
import Foundation
@testable import SharedKit

@Suite struct CodeLanguageTests {
    @Test func detection() {
        #expect(CodeLanguage.detect("def fibonacci(n):\n    if n <= 0:\n        return []") == .python)
        #expect(CodeLanguage.detect("public class Somme {\n    public static int f(int[] a) { return 0; }\n}") == .java)
        #expect(CodeLanguage.detect("import SwiftUI\nstruct A: View { @State var x = 0 }") == .swift)
        #expect(CodeLanguage.detect("const f = (a) => console.log(a)") == .javascript)
        #expect(CodeLanguage.detect("SELECT name FROM users WHERE id = 1") == .sql)
        #expect(CodeLanguage.detect("{\"nom\": \"Camille\", \"age\": 3}") == .json)
        #expect(CodeLanguage.detect("package main\nimport \"fmt\"\nfunc main() { fmt.Println(1) }") == .go)
        #expect(CodeLanguage.detect("Bonjour, comment vas-tu ?") == .plain)
        #expect(CodeLanguage.detect("```rust\nlet x = 1;\n```") == .rust)
    }
}

@Suite struct SyntaxHighlighterTests {
    private func kinds(_ text: String, _ language: CodeLanguage) -> [(String, SyntaxToken.Kind)] {
        SyntaxHighlighter.tokens(in: text, language: language).map { ((text as NSString).substring(with: $0.range), $0.kind) }
    }

    @Test func motsClesChainesCommentaires() {
        let tokens = kinds("let x = \"a // b\" // fin\nreturn 42", .swift)
        #expect(tokens.contains { $0 == ("let", .keyword) })
        #expect(tokens.contains { $0 == ("\"a // b\"", .string) })
        #expect(tokens.contains { $0 == ("// fin", .comment) })
        #expect(tokens.contains { $0 == ("42", .number) })
        #expect(tokens.contains { $0 == ("return", .keyword) })
    }

    @Test func typesEtFonctions() {
        let tokens = kinds("String.init(x) + compute (y)", .swift)
        #expect(tokens.contains { $0 == ("String", .type) })
        #expect(tokens.contains { $0 == ("compute", .function) })
    }

    @Test func commentaireDeBlocEtPython() {
        #expect(kinds("/* a\nb */ int x;", .c).first! == ("/* a\nb */", .comment))
        #expect(kinds("# note\nx = 'a'", .python).map(\.1) == [.comment, .string])
        #expect(SyntaxHighlighter.tokens(in: "texte", language: .plain).isEmpty)
    }

    @Test func sqlSansCasse() {
        #expect(kinds("select * FROM t", .sql).map(\.1) == [.keyword, .keyword])
    }
}

@Suite struct CodeEditingTests {
    private func typed(_ keys: [String], start: String = "") -> EditableLine {
        var line = EditableLine(start)
        for key in keys { CodeEditing.type(key, in: &line) }
        return line
    }

    @Test func fermetureAutomatique() {
        let line = typed(["f", "("])
        #expect(line.text == "f()" && line.caret == 2)
        // Le fermant tapé saute celui déjà présent.
        #expect(typed(["(", "a", ")"]).text == "(a)")
        #expect(typed(["\"", "x", "\""]).text == "\"x\"")
        // Apostrophe dans un mot : pas de paire.
        #expect(typed(["l", "'"]).text == "l'")
        // Devant un mot : pas de paire.
        var line2 = EditableLine("mot")
        line2.setCaret(0)
        CodeEditing.type("(", in: &line2)
        #expect(line2.text == "(mot")
    }

    @Test func selectionEntouree() {
        var line = EditableLine("a + b")
        line.selectAll()
        CodeEditing.type("(", in: &line)
        #expect(line.text == "(a + b)" && line.selectedText == "a + b")
    }

    @Test func indentationAutomatique() {
        var line = EditableLine("if x {}")
        line.setCaret(6)
        CodeEditing.newline(in: &line, language: .swift)
        #expect(line.text == "if x {\n    \n}")
        #expect(line.caret == 11)
        CodeEditing.type("y", in: &line)
        CodeEditing.newline(in: &line, language: .swift)
        #expect(line.text == "if x {\n    y\n    \n}")

        var python = EditableLine("def f():")
        CodeEditing.newline(in: &python, language: .python)
        #expect(python.text == "def f():\n    ")
    }

    @Test func tabulationEtEffacement() {
        var line = EditableLine("    ")
        CodeEditing.deleteBackward(in: &line)
        #expect(line.text == "")
        var pair = EditableLine("()")
        pair.setCaret(1)
        CodeEditing.deleteBackward(in: &pair)
        #expect(pair.text == "")
        var block = EditableLine("a\nb")
        block.selectAll()
        CodeEditing.tab(in: &block)
        #expect(block.text == "    a\n    b")
    }

    @Test func pairesDeLaBarre() {
        var line = EditableLine()
        CodeEditing.insertPair("<", ">", in: &line)
        #expect(line.text == "<>" && line.caret == 1)
    }

    @Test func curseurVertical() {
        var line = EditableLine("abcd\nxy\nlonger")
        line.setCaret(3)
        CodeEditing.moveCaret(lines: 1, in: &line)
        #expect(line.caret == 7)   // fin de « xy »
        CodeEditing.moveCaret(lines: 1, in: &line)
        #expect(line.caret == 10)  // colonne 2 de « longer »
        CodeEditing.moveCaret(lines: -2, in: &line)
        #expect(line.caret == 2)
    }
}

@Suite struct CodeDiffTests {
    @Test func avantApres() {
        let diff = CodeDiff.lines(from: "a\nb\nc", to: "a\nB\nc\nd")
        #expect(diff.map(\.kind) == [.same, .removed, .added, .same, .added])
        #expect(CodeDiff.summary(diff) == (added: 2, removed: 1))
        // Espaces en fin de ligne ignorés.
        #expect(CodeDiff.lines(from: "x  ", to: "x").map(\.kind) == [.same])
    }

    @Test func blocsDeCode() {
        let response = "Voici :\n```python\nprint(1)\n```\nPuis\n```\nx = 2\n```"
        #expect(CodeBlocks.segments(of: response) == [
            .text("Voici :"), .code("print(1)", language: .python), .text("Puis"), .code("x = 2", language: nil),
        ])
        #expect(CodeBlocks.code(in: response) == "print(1)\n\nx = 2")
        #expect(CodeBlocks.code(in: "pas de code") == nil)
        // Réponse en cours : bloc non refermé.
        #expect(CodeBlocks.segments(of: "```js\nlet a") == [.code("let a", language: .javascript)])
    }
}
