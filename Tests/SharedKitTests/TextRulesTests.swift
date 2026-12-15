import Testing
@testable import SharedKit

struct TextRulesTests {
    @Test func majusculeEnDebutDeChamp() {
        #expect(TextRules.shouldAutoCapitalize(before: nil, mode: .sentences))
        #expect(TextRules.shouldAutoCapitalize(before: "", mode: .sentences))
        #expect(TextRules.shouldAutoCapitalize(before: "   ", mode: .sentences))
    }

    @Test func majusculeApresFinDePhrase() {
        #expect(TextRules.shouldAutoCapitalize(before: "Bonjour. ", mode: .sentences))
        #expect(TextRules.shouldAutoCapitalize(before: "Quoi ? ", mode: .sentences))
        #expect(TextRules.shouldAutoCapitalize(before: "Super !  ", mode: .sentences))
        #expect(TextRules.shouldAutoCapitalize(before: "Ligne\n", mode: .sentences))
    }

    @Test func pasDeMajusculeAuMilieuDUnePhrase() {
        #expect(!TextRules.shouldAutoCapitalize(before: "Bonjour ", mode: .sentences))
        #expect(!TextRules.shouldAutoCapitalize(before: "Bonjour.", mode: .sentences))
        #expect(!TextRules.shouldAutoCapitalize(before: "Bonj", mode: .sentences))
    }

    @Test func modesDeMajuscule() {
        #expect(!TextRules.shouldAutoCapitalize(before: nil, mode: .none))
        #expect(TextRules.shouldAutoCapitalize(before: "abc", mode: .allCharacters))
        #expect(TextRules.shouldAutoCapitalize(before: "Jean ", mode: .words))
        #expect(!TextRules.shouldAutoCapitalize(before: "Jean", mode: .words))
    }

    @Test func doubleEspace() {
        #expect(TextRules.shouldConvertDoubleSpace(before: "salut "))
        #expect(TextRules.shouldConvertDoubleSpace(before: "en 2026 "))
        #expect(TextRules.shouldConvertDoubleSpace(before: "(ok) "))
        #expect(!TextRules.shouldConvertDoubleSpace(before: "salut. "))
        #expect(!TextRules.shouldConvertDoubleSpace(before: "salut  "))
        #expect(!TextRules.shouldConvertDoubleSpace(before: " "))
        #expect(!TextRules.shouldConvertDoubleSpace(before: "salut"))
        #expect(!TextRules.shouldConvertDoubleSpace(before: nil))
    }

    @Test func suppressionParMot() {
        #expect(TextRules.wordDeletionLength(before: "Bonjour le monde") == 5)
        #expect(TextRules.wordDeletionLength(before: "Bonjour le monde  ") == 7)
        #expect(TextRules.wordDeletionLength(before: "l'arbre") == 5)
        #expect(TextRules.wordDeletionLength(before: "fin.") == 1)
        #expect(TextRules.wordDeletionLength(before: "") == 1)
        #expect(TextRules.wordDeletionLength(before: nil) == 1)
    }
}
