import Foundation
import Testing
@testable import SharedKit

// MARK: - Outils de test

/// Petit modèle français écrit dans un fichier temporaire, avec le vrai schéma.
private func makeTestModel() throws -> NGramModel {
    let path = FileManager.default.temporaryDirectory
        .appendingPathComponent("swyp-test-\(UUID().uuidString).sqlite").path
    do {
        let db = try SQLiteDatabase(path: path, mode: .readWrite)
        try db.execute(NGramModel.schema)
        let words: [(Int, String, Int)] = [
            (0, "<s>", 1000), (1, "je", 900), (2, "suis", 400), (3, "sur", 600), (4, "était", 300),
            (5, "bonjour", 200), (6, "bonsoir", 50), (7, "content", 100), (8, "ça", 250), (9, "a", 800),
            (10, "à", 700), (11, "j'", 300), (12, "ai", 350), (13, "Paris", 80),
        ]
        try db.run("INSERT INTO meta VALUES ('total', '10000')")
        for (id, word, count) in words {
            try db.run("INSERT INTO words VALUES (?1, ?2, ?3, ?4, ?5)",
                       [.int(id), .text(word), .text(word.lowercased()), .text(TextFolding.fold(word)), .int(count)])
        }
        for (w1, w2, count) in [(0, 1, 500), (1, 2, 300), (1, 3, 5), (0, 5, 100), (11, 12, 280)] {
            try db.run("INSERT INTO bigrams VALUES (?1, ?2, ?3)", [.int(w1), .int(w2), .int(count)])
        }
        try db.run("INSERT INTO trigrams VALUES (1, 2, 7, 120)")
    }
    return try NGramModel(path: path, language: .french)
}

/// Correcteur factice : mots valides et propositions fixés par le test.
@MainActor
private final class FakeSpellChecker: SpellChecking {
    var valid: Set<String> = []
    var guessTable: [String: [String]] = [:]

    func isValid(_ word: String, language: Language) -> Bool { valid.contains(word.lowercased()) }
    func guesses(for word: String, language: Language) -> [String] { guessTable[word.lowercased()] ?? [] }
}

@MainActor
private func makeEngine(spellChecker: FakeSpellChecker = FakeSpellChecker()) throws -> SuggestionEngine {
    let model = try makeTestModel()
    return SuggestionEngine(personal: try PersonalLexicon(url: nil), spellChecker: spellChecker) {
        $0 == .french ? model : nil
    }
}

private func context(_ text: String?) -> TypingContext {
    Tokenizer.context(before: text, language: .french)
}

// MARK: - Découpage et contexte

struct TokenizerTests {
    @Test func debutDeChamp() {
        let empty = context(nil)
        #expect(empty.previousWords == ["<s>"])
        #expect(empty.currentWord.isEmpty)
        #expect(empty.isSentenceStart)
    }

    @Test func motEnCoursEtDeuxMotsPrecedents() {
        let ctx = context("Hier soir je sui")
        #expect(ctx.previousWords == ["soir", "je"])
        #expect(ctx.currentWord == "sui")
        #expect(!ctx.isSentenceStart)
    }

    @Test func nouvellePhrase() {
        let ctx = context("Il pleut. Je")
        #expect(ctx.previousWords == ["<s>"])
        #expect(ctx.currentWord == "Je")
        #expect(ctx.isSentenceStart)
    }

    @Test func elisions() {
        #expect(context("j'").previousWords == ["<s>", "j'"])
        #expect(context("j'").currentWord.isEmpty)
        #expect(context("l'ar").currentWord == "ar")
        #expect(context("aujourd'").currentWord == "aujourd'")
        let words = Tokenizer.tokens(in: "jusqu'à l’arbre aujourd'hui", language: .french)
        #expect(words == [.word("jusqu'"), .word("à"), .word("l'"), .word("arbre"), .word("aujourd'hui")])
        #expect(Tokenizer.tokens(in: "don't", language: .english) == [.word("don't")])
    }

    @Test func lePonctuationCoupeLeContexte() {
        let ctx = context("Bon, alors")
        #expect(ctx.previousWords.isEmpty)
        #expect(ctx.currentWord == "alors")
    }

    @Test func casse() {
        #expect(Casing.apply(typed: "Bonj", to: "bonjour", sentenceStart: false) == "Bonjour")
        #expect(Casing.apply(typed: "BONJ", to: "bonjour", sentenceStart: false) == "BONJOUR")
        #expect(Casing.apply(typed: "", to: "je", sentenceStart: true) == "Je")
        #expect(Casing.apply(typed: "pa", to: "Paris", sentenceStart: false) == "Paris")
    }

    @Test func distanceDEdition() {
        #expect(EditDistance.between("bonjour", "bonjour") == 0)
        #expect(EditDistance.between("bonjoir", "bonjour") == 1)
        #expect(EditDistance.between("teh", "the") == 1)   // inversion
        #expect(EditDistance.between("", "abc") == 3)
    }
}

// MARK: - Moteur

@MainActor
struct SuggestionEngineTests {
    @Test func predictionDuMotSuivant() throws {
        let engine = try makeEngine()
        let result = engine.suggestions(for: context("je "), language: .french, autocorrect: true)
        // La meilleure prédiction est au milieu.
        #expect(result.suggestions[1].text == "suis")
        #expect(result.suggestions.allSatisfy { $0.kind == .prediction })
    }

    @Test func leTrigrammePasseAvantLeBigramme() throws {
        let engine = try makeEngine()
        let result = engine.suggestions(for: context("je suis "), language: .french, autocorrect: true)
        #expect(result.suggestions.map(\.text) == ["content"])
    }

    @Test func majusculeEnDebutDePhrase() throws {
        let engine = try makeEngine()
        let result = engine.suggestions(for: context(""), language: .french, autocorrect: true)
        #expect(result.suggestions.contains { $0.text == "Je" })
    }

    @Test func leContexteBatLaFrequence() throws {
        // « sur » est plus fréquent que « suis », mais après « je » c'est « suis ».
        let engine = try makeEngine()
        let result = engine.suggestions(for: context("je su"), language: .french, autocorrect: true)
        #expect(result.suggestions.first?.kind == .typed)
        #expect(result.suggestions[1].text == "suis")
    }

    @Test func accentsRestaures() throws {
        let engine = try makeEngine()
        #expect(engine.autocorrection(for: context("il etait"), language: .french)?.text == "était")
        #expect(engine.autocorrection(for: context("Ca"), language: .french)?.text == "Ça")
    }

    @Test func motValideIntact() throws {
        let engine = try makeEngine()
        #expect(engine.autocorrection(for: context("il a"), language: .french) == nil)
        #expect(engine.autocorrection(for: context("SNCF"), language: .french) == nil)
    }

    @Test func fauteDeFrappeCorrigeeParFrequence() throws {
        let checker = FakeSpellChecker()
        checker.guessTable["bonjoir"] = ["bonsoir", "bonjour"]
        let engine = try makeEngine(spellChecker: checker)
        let correction = engine.autocorrection(for: context("bonjoir"), language: .french)
        #expect(correction?.text == "bonjour")
        #expect(correction?.isAutocorrection == true)
    }

    @Test func motInconnuDuModeleMaisValide() throws {
        let checker = FakeSpellChecker()
        checker.valid = ["anticonstitutionnellement"]
        let engine = try makeEngine(spellChecker: checker)
        #expect(engine.autocorrection(for: context("anticonstitutionnellement"), language: .french) == nil)
    }

    @Test func raccourciIOS() throws {
        let engine = try makeEngine()
        engine.shortcuts = ["adr": "12 rue de la Paix"]
        #expect(engine.autocorrection(for: context("adr"), language: .french)?.text == "12 rue de la Paix")
    }

    @Test func correctionRefuseeNeRevientPas() throws {
        let engine = try makeEngine()
        engine.rejectedCorrections.insert("etait")
        #expect(engine.autocorrection(for: context("etait"), language: .french) == nil)
    }

    @Test func apprentissagePersonnel() throws {
        let checker = FakeSpellChecker()
        checker.guessTable["swyp"] = ["swap"]
        let engine = try makeEngine(spellChecker: checker)
        let personal = try #require(engine.personal)

        // Un mot inconnu tapé une fois n'est pas encore « connu » (ce peut être une faute).
        engine.learn("swyp", previous: "je", accepted: false, atSentenceStart: false)
        #expect(personal.entry(for: "swyp")?.isKnown == false)
        // La deuxième fois, si.
        engine.learn("swyp", previous: "je", accepted: false, atSentenceStart: false)
        #expect(personal.entry(for: "swyp")?.isKnown == true)
        #expect(engine.autocorrection(for: context("swyp"), language: .french) == nil)
        // Et il est proposé.
        let result = engine.suggestions(for: context("je sw"), language: .french, autocorrect: true)
        #expect(result.suggestions.contains { $0.text == "swyp" })
    }

    @Test func effacementDesMotsAppris() throws {
        let lexicon = try PersonalLexicon(url: nil)
        lexicon.record("bonjour", previous: nil, accepted: true, display: "bonjour")
        #expect(lexicon.wordCount() == 1)
        lexicon.eraseAll()
        #expect(lexicon.wordCount() == 0)
    }

    @Test func pasDApprentissageDesChiffresNiDesPhrases() {
        #expect(!PersonalLexicon.isLearnable("0612345678"))
        #expect(!PersonalLexicon.isLearnable("deux mots"))
        #expect(PersonalLexicon.isLearnable("aujourd'hui"))
    }
}

// MARK: - Annulation

struct AutocorrectionUndoTests {
    @Test func annulationJusteApres() {
        let record = AutocorrectionRecord(original: "etait", replacement: "était", separator: " ")
        #expect(record.canUndo(before: "Il était "))
        #expect(!record.canUndo(before: "Il était l"))
        #expect(record.charactersToDelete == 6)
        #expect(record.restoredText == "etait")
    }

    @Test func laPonctuationEstGardee() {
        let record = AutocorrectionRecord(original: "bonjoir", replacement: "bonjour", separator: ",")
        #expect(record.restoredText == "bonjoir,")
    }
}

// MARK: - Modèles embarqués

@MainActor
struct BundledModelTests {
    @Test(arguments: Language.allCases)
    func leModeleSeCharge(language: Language) throws {
        let model = try #require(NGramModel.bundled(language))
        #expect(model.totalCount > 100_000)
    }

    @Test func predictionsFrancaisesReelles() throws {
        let engine = SuggestionEngine(personal: nil, spellChecker: FakeSpellChecker())
        let afterJe = engine.suggestions(for: context("Je "), language: .french, autocorrect: false)
        #expect(afterJe.suggestions.contains { $0.text == "suis" })
        #expect(engine.autocorrection(for: context("deja"), language: .french)?.text == "déjà")
    }

    @Test func predictionsAnglaisesReelles() throws {
        let engine = SuggestionEngine(personal: nil, spellChecker: FakeSpellChecker())
        let ctx = Tokenizer.context(before: "I don't ", language: .english)
        let result = engine.suggestions(for: ctx, language: .english, autocorrect: false)
        #expect(result.suggestions.contains { $0.text == "know" })
    }
}

@Suite @MainActor struct AdaptiveTypingTests {
    @Test func bilingualPhrases() {
        let detector = LanguageDetector()
        #expect(detector.detect(in: "Merci pour ton aide. How are", current: .french) == .english)
        #expect(detector.detect(in: "Thank you for the update je suis", current: .english) == .french)
        #expect(detector.detect(in: "Hello", current: .french) == .french)
        #expect(detector.detect(in: "merci", current: .english) == .english)
        #expect(detector.detect(in: "Je suis ready", current: .french) == .french)
        #expect(detector.detect(in: "This is cool merci", current: .english) == .english)
    }

    @Test func ambiguousAndTechnicalWords() throws {
        let checker = FakeSpellChecker()
        checker.guessTable = ["suir": ["suis", "sur"], "sui": ["suis"], "abcd": ["bonjour"]]
        let engine = try makeEngine(spellChecker: checker)
        for word in ["suir", "sui", "abCd", "sUir", "abc123", "bonjour Suir"] {
            #expect(engine.autocorrection(for: context(word), language: .french) == nil)
        }
        let options = engine.suggestions(for: context("suir"), language: .french, autocorrect: true)
        #expect(options.suggestions.contains { $0.text == "suis" && !$0.isAutocorrection })
        #expect(engine.autocorrection(for: context("je suir"), language: .french)?.text == "suis")
    }

    @Test func repeatedHabitsBeatIsolatedPairs() throws {
        let engine = try makeEngine()
        for _ in 0..<4 {
            engine.learn("sudoku", previous: "je", accepted: true, atSentenceStart: false)
        }
        engine.learn("surf", previous: "je", accepted: true, atSentenceStart: false)
        let result = engine.suggestions(for: context("je su"), language: .french, autocorrect: true)
        #expect(result.suggestions[1].text == "sudoku")
        engine.personal = nil
        let plain = engine.suggestions(for: context("je su"), language: .french, autocorrect: true)
        #expect(plain.suggestions[1].text == "suis")
    }

    @Test func accentsInBundledCorpus() {
        let engine = SuggestionEngine(personal: nil, spellChecker: FakeSpellChecker())
        for (word, expected) in [("ca", "ça"), ("etait", "était"), ("deja", "déjà")] {
            #expect(engine.autocorrection(for: context(word), language: .french)?.text == expected)
        }
        for word in ["the", "la", "ou", "sur", "cafe"] {
            #expect(engine.autocorrection(for: context(word), language: .french) == nil)
        }
        engine.contactNames = ["ca"]
        #expect(engine.autocorrection(for: context("Ca"), language: .french) == nil)
    }

    @Test func recentChoices() {
        let entry = PersonalEntry(word: "Swyp", lower: "swyp", count: 4, accepted: true, updated: 100)
        #expect(entry.preference(at: 100) > entry.preference(at: 100 + 86400 * 28))
    }
}
