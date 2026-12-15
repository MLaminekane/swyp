import Testing
@testable import SharedKit

/// Ligne éditable de la demande à l'IA : curseur, sélection, mots.
struct EditableLineTests {
    @Test func insertionAuCurseur() {
        var line = EditableLine("Écris un mail")
        line.setCaret(6)
        line.insert("vite ")
        #expect(line.text == "Écris vite un mail")
        #expect(line.caret == 11)
    }

    @Test func remplaceLaSelection() {
        var line = EditableLine("Écris un mail court")
        line.selectWord(at: 10)
        #expect(line.selectedText == "mail")
        line.insert("message")
        #expect(line.text == "Écris un message court")
        #expect(!line.hasSelection)
        #expect(line.caret == 16)
    }

    @Test func effacement() {
        var line = EditableLine("abc")
        line.setCaret(2)
        line.deleteBackward()
        #expect(line.text == "ac")
        #expect(line.caret == 1)
        line.selectAll()
        line.deleteBackward()
        #expect(line.isEmpty)
        line.deleteBackward()
        #expect(line.isEmpty)
    }

    @Test func emojisEtAccentsComptentPourUn() {
        var line = EditableLine("👍🏽é")
        #expect(line.count == 2)
        line.deleteBackward()
        #expect(line.text == "👍🏽")
        #expect(line.utf16Offset(of: 1) == 4)
        #expect(line.characterOffset(utf16: 4) == 1)
        #expect(line.characterOffset(utf16: 2) == 0)   // au milieu de l'emoji
    }

    @Test func motLePlusProche() {
        let line = EditableLine("un  mot")
        #expect(line.wordRange(at: 0) == 0..<2)
        #expect(line.wordRange(at: 2) == 0..<2)   // juste après « un »
        #expect(line.wordRange(at: 4) == 4..<7)
    }

    @Test func deplacements() {
        var line = EditableLine("Écris un mail")
        line.moveCaret(words: -1)
        #expect(line.caret == 9)
        line.moveCaret(words: -2)
        #expect(line.caret == 0)
        line.moveCaret(words: 1)
        #expect(line.caret == 5)
        line.moveCaret(by: -10)
        #expect(line.caret == 0)
        line.selectWord(at: 7)
        line.moveCaret(by: 1)
        #expect(line.caret == 8)
        #expect(!line.hasSelection)
    }

    @Test func selectionDansLesDeuxSens() {
        var line = EditableLine("abcdef")
        line.select(from: 4, to: 1)
        #expect(line.selection == 1..<4)
        line.select(from: -3, to: 99)
        #expect(line.selection == 0..<6)
    }
}
