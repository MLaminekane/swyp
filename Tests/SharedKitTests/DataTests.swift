import Foundation
import Testing
@testable import SharedKit

@Suite struct LexiconManagementTests {
    @Test func listeRechercheEtSuppression() throws {
        let lexicon = try PersonalLexicon(url: nil)
        lexicon.record("Swyp", previous: nil, accepted: false, display: "Swyp")
        lexicon.record("swyp", previous: nil, accepted: false, display: nil)
        lexicon.record("café", previous: "swyp", accepted: true, display: "café")
        #expect(lexicon.entries().map(\.lower) == ["swyp", "café"])
        #expect(lexicon.entries(matching: "CAFE").map(\.word) == ["café"])
        lexicon.delete(lower: "swyp")
        #expect(lexicon.entries().map(\.lower) == ["café"])
        #expect(lexicon.snapshot().bigrams.isEmpty)   // l'enchaînement « swyp café » est oublié aussi
    }

    @Test func ajoutManuel() throws {
        let lexicon = try PersonalLexicon(url: nil)
        #expect(lexicon.addWord("  Camille "))
        #expect(!lexicon.addWord("deux mots"))
        #expect(!lexicon.addWord("x"))
        let entry = try #require(lexicon.entry(for: "camille"))
        #expect(entry.word == "Camille" && entry.isKnown)
    }

    @Test func fusionGardeLePlusGrandCompteur() throws {
        let lexicon = try PersonalLexicon(url: nil)
        lexicon.record("bonjour", previous: nil, accepted: false, display: nil)
        lexicon.merge(.init(words: [.init(word: "bonjour", count: 5, accepted: false),
                                    .init(word: "salut", count: 2, accepted: true)],
                            bigrams: [.init(prev: "bonjour", next: "salut", count: 3)]))
        #expect(lexicon.entry(for: "bonjour")?.count == 5)
        #expect(lexicon.entry(for: "salut")?.accepted == true)
        #expect(lexicon.snapshot().bigrams == [.init(prev: "bonjour", next: "salut", count: 3)])
    }
}

@Suite struct SwypBackupTests {
    private func makeDefaults() -> UserDefaults {
        let name = "swyp.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func affichageToucheEmoji() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        #expect(settings.showsEmojiKey)
        for show in [false, true] {
            settings.showsEmojiKey = show
            store.save(settings)
            #expect(SettingsStore(defaults: defaults).load().showsEmojiKey == show)
        }
    }

    @Test func allerRetour() throws {
        let source = makeDefaults()
        source.set(false, forKey: "settings.haptics")
        source.set("deepseek", forKey: "settings.aiProvider")
        source.set(["👍🏽"], forKey: "emoji.recents")
        source.set("ignoré", forKey: "autre.cle")
        let lexicon = try PersonalLexicon(url: nil)
        lexicon.addWord("Swyp")
        let snippets = try SnippetStore(url: nil)
        try snippets.save(Snippet(id: "a", title: "Adresse", shortcut: ";adr", content: "1 rue X"))

        let data = try SwypBackup.export(defaults: source, lexicon: lexicon, snippets: snippets)

        let target = makeDefaults()
        let newLexicon = try PersonalLexicon(url: nil)
        let newSnippets = try SnippetStore(url: nil)
        try newSnippets.save(Snippet(id: "b", title: "Autre", shortcut: ";adr", content: "conflit"))
        let report = try SwypBackup.restore(data, defaults: target, lexicon: newLexicon, snippets: newSnippets)

        #expect(target.object(forKey: "settings.haptics") as? Bool == false)
        #expect(target.string(forKey: "settings.aiProvider") == "deepseek")
        #expect(target.stringArray(forKey: "emoji.recents") == ["👍🏽"])
        #expect(target.object(forKey: "autre.cle") == nil)
        #expect(SettingsStore(defaults: target).load().aiProvider == .deepseek)
        #expect(newLexicon.entry(for: "swyp")?.word == "Swyp")
        #expect(report.words == 1 && report.snippets == 0 && report.skippedSnippets == 1)
        #expect(report.preferences == 3)
    }

    @Test func fichierInvalide() {
        #expect(throws: SwypBackup.BackupError.invalidFile) {
            try SwypBackup.restore(Data("{}".utf8), defaults: makeDefaults(), lexicon: nil, snippets: nil)
        }
        #expect(throws: SwypBackup.BackupError.newerVersion(99)) {
            try SwypBackup.restore(Data(#"{"format":"swyp-backup","version":99}"#.utf8),
                                   defaults: makeDefaults(), lexicon: nil, snippets: nil)
        }
    }

    @Test func nomDuFichier() {
        #expect(SwypBackup.fileName(at: Date(timeIntervalSince1970: 1_800_000_000)).hasPrefix("Swyp-2027-01-"))
    }
}
