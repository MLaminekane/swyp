import Foundation
import UIKit
import Testing
@testable import SharedKit

// MARK: - Presse-papiers

struct ClipboardFilterTests {
    @Test func contenusSensibles() {
        #expect(ClipboardFilter.looksSensitive("123456"))                         // code SMS
        #expect(ClipboardFilter.looksSensitive("4111 1111 1111 1111"))            // carte (Luhn valide)
        #expect(ClipboardFilter.looksSensitive("FR76 3000 6000 0112 3456 7890 189"))   // IBAN
        #expect(ClipboardFilter.looksSensitive("Tr0ub4dor&3"))                    // mot de passe probable
    }

    @Test func contenusOrdinaires() {
        #expect(!ClipboardFilter.looksSensitive("bonjour tout le monde"))
        #expect(!ClipboardFilter.looksSensitive("06 12 34 56 78"))
        #expect(!ClipboardFilter.looksSensitive("https://www.apple.com/fr/Iphone-17"))
        #expect(!ClipboardFilter.looksSensitive("prenom.nom@exemple.fr"))
        #expect(!ClipboardFilter.looksSensitive("4111 1111 1111 1112"))           // Luhn invalide
        #expect(!ClipboardFilter.looksSensitive("42"))                            // trop court pour un code
    }

    @Test func typesMasquesDesGestionnairesDeMotsDePasse() {
        #expect(!ClipboardFilter.shouldStore("texte", pasteboardTypes: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
                                             excludeSensitive: false))
        #expect(ClipboardFilter.shouldStore("texte", pasteboardTypes: ["public.utf8-plain-text"], excludeSensitive: true))
        #expect(!ClipboardFilter.shouldStore("   \n", pasteboardTypes: [], excludeSensitive: false))
    }

    @Test func filtreSensibleDesactivable() {
        #expect(ClipboardFilter.shouldStore("123456", pasteboardTypes: [], excludeSensitive: false))
        #expect(!ClipboardFilter.shouldStore("123456", pasteboardTypes: [], excludeSensitive: true))
    }
}

struct ClipboardStoreTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func dedoublonneEtRemonteEnTete() throws {
        let store = try ClipboardStore(url: nil)
        store.add("a", at: start)
        store.add("b", at: start + 1)
        store.add("a", at: start + 2)
        #expect(store.items().map(\.text) == ["a", "b"])
    }

    @Test func garde50ElementsPlusLesEpingles() throws {
        let store = try ClipboardStore(url: nil)
        store.add("épinglé", at: start)
        let pinned = try #require(store.items().first)
        store.setPinned(true, id: pinned.id)
        for index in 1...60 { store.add("texte \(index)", at: start + Double(index)) }
        let items = store.items()
        #expect(items.count == ClipboardStore.maxItems + 1)
        #expect(items.first?.text == "épinglé")
        #expect(items[1].text == "texte 60")
        #expect(!items.contains { $0.text == "texte 10" })
    }

    @Test func effacementAutomatiqueEtManuel() throws {
        let store = try ClipboardStore(url: nil)
        store.add("vieux", at: start)
        store.add("vieux épinglé", at: start)
        store.add("récent", at: start + 86_400 * 6)
        let pinned = try #require(store.items().first { $0.text == "vieux épinglé" })
        store.setPinned(true, id: pinned.id)

        store.purge(olderThan: 0, now: start + 86_400 * 10)          // « jamais »
        #expect(store.count() == 3)
        store.purge(olderThan: 7, now: start + 86_400 * 10)
        #expect(Set(store.items().map(\.text)) == ["vieux épinglé", "récent"])

        store.clearUnpinned()
        #expect(store.items().map(\.text) == ["vieux épinglé"])
        store.delete(id: pinned.id)
        #expect(store.count() == 0)
    }
}

// MARK: - Emojis

struct EmojiCatalogTests {
    private static let catalog = EmojiCatalog.bundled(maxVersion: 17.0)

    @Test func chargeLeCatalogue() throws {
        let catalog = try #require(Self.catalog)
        #expect(catalog.emojis.count > 1800)
        #expect(Set(catalog.emojis.map(\.category)) == Set(EmojiCategory.allCases).subtracting([.recents]))
        let thumbsUp = try #require(catalog.emoji(matching: "👍"))
        #expect(thumbsUp.skinTones.count == 5)
        #expect(catalog.emoji(matching: "👍🏽")?.value == "👍")
    }

    @Test func filtreLesEmojisTropRecents() throws {
        let recent = try #require(EmojiCatalog.bundled(maxVersion: 17.0))
        let old = try #require(EmojiCatalog.bundled(maxVersion: 15.0))
        #expect(old.emojis.count < recent.emojis.count)
    }

    @Test func rechercheEnFrancais() throws {
        let catalog = try #require(Self.catalog)
        #expect(catalog.search("coeur", language: .french).prefix(5).contains { $0.value == "❤️" })
        #expect(catalog.search("chat", language: .french).prefix(5).contains { $0.value == "🐱" })
        #expect(catalog.search("pouce haut", language: .french).contains { $0.value == "👍" })
        #expect(catalog.search("drapeau france", language: .french).contains { $0.value == "🇫🇷" })
    }

    @Test func rechercheEnAnglaisEtRepli() throws {
        let catalog = try #require(Self.catalog)
        #expect(catalog.search("heart", language: .english).prefix(5).contains { $0.value == "❤️" })
        // Un mot anglais tapé avec le clavier en français trouve quand même.
        #expect(catalog.search("heart", language: .french).contains { $0.value == "❤️" })
        #expect(catalog.search("", language: .french).isEmpty)
        #expect(catalog.search("zzzqqq", language: .french).isEmpty)
    }
}

struct EmojiPreferencesTests {
    @Test func recentsLimitesEtSansDoublon() {
        let preferences = EmojiPreferences(defaults: nil)
        for index in 0..<40 { preferences.record("e\(index)") }
        preferences.record("e10")
        #expect(preferences.recents.count == EmojiPreferences.maxRecents)
        #expect(preferences.recents.first == "e10")
        #expect(preferences.recents.filter { $0 == "e10" }.count == 1)
    }

    @Test func teintMemorise() throws {
        let catalog = try #require(EmojiCatalog.bundled(maxVersion: 17.0))
        let thumbsUp = try #require(catalog.emoji(matching: "👍"))
        let preferences = EmojiPreferences(defaults: nil)
        #expect(preferences.displayedValue(for: thumbsUp) == "👍")
        preferences.setVariant(thumbsUp.skinTones[2], for: thumbsUp)
        #expect(preferences.displayedValue(for: thumbsUp) == thumbsUp.skinTones[2])
        preferences.setVariant("👍", for: thumbsUp)
        #expect(preferences.displayedValue(for: thumbsUp) == "👍")
    }
}

// MARK: - Trackpad et disposition

struct VisualLinesTests {
    private let font = UIFont.systemFont(ofSize: 17)

    private func offset(_ before: String, _ after: String, up: Bool, width: CGFloat = 320) -> Int? {
        VisualLines.verticalOffset(before: before, after: after, up: up, width: width, font: font)
    }

    @Test func entreVraisRetoursALaLigneGardeLaColonne() {
        #expect(offset("aa\naa", "", up: true) == -3)
        #expect(offset("aa", "\naa", up: false) == 3)
        // Ligne du dessous plus courte : fin de cette ligne.
        #expect(offset("aaaaaa", "\na", up: false) == 2)
    }

    @Test func ligneRepliéeSansRetourALaLigne() throws {
        // ~60 caractères dans 120 pt : plusieurs lignes visuelles, aucun « \n ».
        let text = String(repeating: "mot ", count: 15)
        let cursor = text.index(text.startIndex, offsetBy: 30)
        let before = String(text[..<cursor]), after = String(text[cursor...])
        let up = try #require(offset(before, after, up: true, width: 120))
        let down = try #require(offset(before, after, up: false, width: 120))
        // Une ligne de ~120 pt contient entre 6 et 20 caractères.
        #expect((-20 ... -6).contains(up))
        #expect((6...20).contains(down))
    }

    @Test func auDelaDesBordsDebutOuFinDuTexte() {
        #expect(offset("abc", "def", up: true) == -3)
        #expect(offset("abc", "def", up: false) == 3)
        #expect(offset("", "def", up: true) == nil)      // déjà au début
        #expect(offset("abc", "", up: false) == nil)     // déjà à la fin
        #expect(offset("", "", up: false) == nil)
    }

    @Test func pasSuccessifsSurUnMemeInstantane() throws {
        // Plusieurs lignes repliées : descendre puis remonter revient au point de départ.
        let text = String(repeating: "abc ", count: 30)
        let layout = try #require(VisualLineLayout(text: text, width: 120, font: font))
        let start = 6
        let down1 = try #require(layout.position(from: start, up: false))
        let down2 = try #require(layout.position(from: down1, up: false))
        #expect(start < down1 && down1 < down2)
        let back = try #require(layout.position(from: down2, up: true))
        #expect(try #require(layout.position(from: back, up: true)) == start)
    }

    @Test func emojisCompteesCommeUnCaractere() throws {
        let layout = try #require(VisualLineLayout(text: "👍🏽a\nbcdefghijk", width: 300, font: font))
        #expect(layout.characterCount == 13)
        #expect(layout.characterIndex(forUTF16: 4) == 1)    // 👍🏽 = 4 unités UTF-16, 1 caractère
        // Fin de la longue ligne → fin de « 👍🏽a » (2 caractères, pas 5 unités UTF-16).
        #expect(layout.position(from: 13, up: true) == 2)
    }

    @Test func colonneGardeeEnTraversantUneLigneCourte() throws {
        // Ligne longue, ligne courte, ligne longue : la colonne d'origine revient.
        let layout = try #require(VisualLineLayout(text: "aaaaaaaaaa\naa\naaaaaaaaaa", width: 300, font: font))
        let start = 8                                   // colonne 8 de la 1re ligne
        let goal = try #require(layout.caretX(at: start))
        let middle = try #require(layout.position(from: start, up: false, goalX: goal))
        #expect(middle == 13)                           // fin de « aa »
        let end = try #require(layout.position(from: middle, up: false, goalX: goal))
        #expect(end == 14 + 8)                          // colonne 8 de la 3e ligne
        // Sans colonne mémorisée, on resterait collé à la colonne 2.
        #expect(layout.position(from: middle, up: false) == 14 + 2)
    }

    @Test func versLaLigneVideFinale() {
        #expect(offset("abc", "\n", up: false) == 1)
    }
}


extension ClipboardStoreTests {
    @Test func classificationAndCleanup() throws {
        let store = try ClipboardStore(url: nil)
        let text = "  Salut\u{00a0}Luc  \r\nÇa va ?\u{200B}  "
        let code = "    func test() {\n        print(42)\n    }\n"
        store.add(text)
        store.add(code)
        store.add("https://swyp.example/path?a=2")
        let items = store.items()
        #expect(items.map(\.kind) == [.link, .code, .text])
        let prose = try #require(items.first { $0.kind == .text })
        #expect(prose.pasteText(clean: true) == "Salut Luc\nÇa va ?")
        #expect(prose.pasteText(clean: false) == text)
        #expect(items.first { $0.kind == .code }?.pasteText(clean: true) == code)
        #expect(ClipKind.classify("www.example.org") == .link)
    }

    @Test func migrateExistingClipboard() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let db = try SQLiteDatabase(path: url.path, mode: .readWrite)
            try db.execute("""
                CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL UNIQUE,
                    created REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0);
                INSERT INTO items VALUES(42, 'https://example.org', 0, 1);
                """)
        }
        let store = try ClipboardStore(url: url)
        store.move(id: 42, to: " Études ")
        store.add("https://example.org")
        let item = try #require(store.items().first)
        #expect(item.id == 42 && item.kind == .link && item.pinned)
        #expect(item.folder == "Études" && item.matches("etudes"))
        store.clearUnpinned()
        #expect(store.count() == 1)
    }
}
