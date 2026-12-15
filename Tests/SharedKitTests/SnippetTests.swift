import Foundation
import Testing
@testable import SharedKit

struct SnippetRendererTests {
    private let now = Date(timeIntervalSince1970: 1_797_206_400)   // 14 décembre 2026, 00:00 UTC
    private let french = Locale(identifier: "fr_FR")

    @Test func variablesDeDateEtHeure() {
        let rendered = SnippetRenderer.render("Le {date} à {heure}", now: now, locale: french)
        #expect(rendered.text.hasPrefix("Le "))
        #expect(rendered.text.contains("2026"))
        #expect(!rendered.text.contains("{"))
        #expect(rendered.cursorOffsetFromEnd == 0)
    }

    @Test func pressePapiersEtAlias() {
        #expect(SnippetRenderer.render("« {presse-papiers} »", clipboard: "bonjour").text == "« bonjour »")
        #expect(SnippetRenderer.render("{clipboard}!", clipboard: "hi").text == "hi!")
        #expect(SnippetRenderer.render("[{presse-papiers}]", clipboard: nil).text == "[]")
        #expect(SnippetRenderer.needsClipboard("a {presse-papiers}"))
        #expect(!SnippetRenderer.needsClipboard("a {date}"))
    }

    @Test func positionDuCurseur() {
        let rendered = SnippetRenderer.render("Bonjour {curseur}, à bientôt")
        #expect(rendered.text == "Bonjour , à bientôt")
        #expect(rendered.cursorOffsetFromEnd == ", à bientôt".count)
        // Seul le premier compte, les suivants disparaissent.
        let twice = SnippetRenderer.render("a{curseur}b{cursor}c")
        #expect(twice.text == "abc")
        #expect(twice.cursorOffsetFromEnd == 2)
    }

    @Test func accoladesInconnuesConservees() {
        #expect(SnippetRenderer.render("{nom} et {date").text == "{nom} et {date")
    }
}

struct SnippetMatcherTests {
    private let matcher = SnippetMatcher(shortcuts: [";adr", ";ad", "/sig", "merci2", ";date"])

    @Test func expansionImmediate() {
        #expect(matcher.immediateShortcut(before: "Mon adresse : ;adr") == ";adr")
        #expect(matcher.immediateShortcut(before: ";ADR") == ";adr")          // casse ignorée
        #expect(matcher.immediateShortcut(before: "(/sig") == "/sig")          // précédé d'une ponctuation
        // « ;ad » est prolongé par « ;adr » : on attend le séparateur.
        #expect(matcher.immediateShortcut(before: "Voir ;ad") == nil)
        #expect(matcher.completedShortcut(before: "Voir ;ad") == ";ad")
    }

    @Test func pasAuMilieuDUnMot() {
        #expect(matcher.completedShortcut(before: "abc;adr") == ";adr")        // « ; » sépare déjà
        #expect(matcher.completedShortcut(before: "remerci2") == nil)          // lettres collées
        #expect(matcher.completedShortcut(before: "merci2") == "merci2")
        // Un raccourci fait de lettres n'est jamais immédiat.
        #expect(matcher.immediateShortcut(before: "merci2") == nil)
    }

    @Test func motEnCoursPourLaBarre() {
        #expect(matcher.partialToken(before: "Bonjour ;a") == ";a")
        #expect(matcher.shortcuts(withPrefix: ";a") == [";ad", ";adr"])
        #expect(matcher.partialToken(before: "Bonjour mer") == nil)            // mot ordinaire : rien
        #expect(matcher.partialToken(before: "merci2") == "merci2")
        #expect(matcher.partialToken(before: "texte ") == nil)
        #expect(matcher.partialToken(before: ";x") == nil)
    }
}

struct SnippetStoreTests {
    @Test func creationMiseAJourEtSuppression() throws {
        let store = try SnippetStore(url: nil)
        var snippet = Snippet(title: "Adresse", shortcut: ";adr", content: "1 rue de Paris")
        try store.save(snippet)
        snippet.content = "2 rue de Lyon"
        try store.save(snippet)
        #expect(store.all() == [snippet])
        store.delete(id: snippet.id)
        #expect(store.count() == 0)
    }

    @Test func raccourciUnique() throws {
        let store = try SnippetStore(url: nil)
        try store.save(Snippet(title: "A", shortcut: ";adr", content: "a"))
        #expect(throws: SnippetStoreError.duplicateShortcut) {
            try store.save(Snippet(title: "B", shortcut: ";ADR", content: "b"))
        }
        // Plusieurs snippets sans raccourci : permis.
        try store.save(Snippet(title: "C", shortcut: "", content: "c"))
        try store.save(Snippet(title: "D", shortcut: "", content: "d"))
        #expect(store.count() == 3)
    }

    @Test func lesPlusUtilisesDAbord() throws {
        let store = try SnippetStore(url: nil)
        let a = Snippet(title: "A", shortcut: ";a1", content: "a")
        let b = Snippet(title: "B", shortcut: ";b1", content: "b")
        try store.save(a)
        try store.save(b)
        store.recordUse(id: b.id)
        #expect(store.all().map(\.title) == ["B", "A"])
    }

    @Test func validationDuRaccourci() {
        let existing = [Snippet(id: "1", title: "A", shortcut: ";adr", content: "a")]
        #expect(SnippetValidation.shortcutError(";a d", id: "2", existing: existing) != nil)
        #expect(SnippetValidation.shortcutError(";", id: "2", existing: existing) != nil)
        #expect(SnippetValidation.shortcutError(";ADR", id: "2", existing: existing) != nil)
        #expect(SnippetValidation.shortcutError(";adr", id: "1", existing: existing) == nil)   // lui-même
        #expect(SnippetValidation.shortcutError("", id: "2", existing: existing) == nil)
    }
}

struct SnippetSearchTests {
    private let snippets = [
        Snippet(title: "Adresse perso", shortcut: ";adr", content: "1 rue de Paris", uses: 1),
        Snippet(title: "Signature", shortcut: ";sig", content: "Cordialement, adresse en bas", uses: 5),
        Snippet(title: "Mon adresse pro", shortcut: ";pro", content: "Bureau", uses: 9),
    ]

    @Test func classement() {
        // Raccourci, puis titre qui commence, puis titre qui contient, puis contenu.
        #expect(SnippetSearch.search("adr", in: snippets).map(\.shortcut) == [";adr", ";pro", ";sig"])
        #expect(SnippetSearch.search("SIGNA", in: snippets).first?.shortcut == ";sig")
        #expect(SnippetSearch.search("zzz", in: snippets).isEmpty)
        #expect(SnippetSearch.search("", in: snippets).count == 3)
    }
}
