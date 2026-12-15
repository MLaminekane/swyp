import Foundation
import Testing
@testable import SharedKit

/// Stockage iCloud en mémoire, partagé par deux « appareils ».
private final class MemoryCloud: CloudKeyValueStore {
    var values: [String: Any] = [:]
    var writes = 0
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    func set(_ value: Any?, forKey key: String) {
        values[key] = value
        writes += 1
    }
    func synchronize() -> Bool { true }
}

@Suite struct CloudSyncTests {
    private func makeDefaults() -> UserDefaults {
        let name = "swyp.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func deuxAppareilsFusionnent() throws {
        let cloud = MemoryCloud()
        let phone = makeDefaults(), pad = makeDefaults()
        let phoneWords = try PersonalLexicon(url: nil), padWords = try PersonalLexicon(url: nil)
        let phoneSnippets = try SnippetStore(url: nil), padSnippets = try SnippetStore(url: nil)

        phone.set(false, forKey: "settings.haptics")
        phone.set("claude", forKey: "settings.aiProvider")
        phoneWords.addWord("Swyp")
        try phoneSnippets.save(Snippet(id: "a", title: "Adresse", shortcut: ";adr", content: "1 rue X"))
        let first = try CloudSync(store: cloud, defaults: phone)
            .sync(lexicon: phoneWords, snippets: phoneSnippets, now: Date(timeIntervalSince1970: 100))
        #expect(first.received == nil && first.sent)

        padWords.addWord("Camille")
        pad.set("deepseek", forKey: "settings.aiProvider")
        let second = try CloudSync(store: cloud, defaults: pad)
            .sync(lexicon: padWords, snippets: padSnippets, now: Date(timeIntervalSince1970: 200))
        #expect(second.received != nil && second.sent)
        #expect(pad.object(forKey: "settings.haptics") as? Bool == false)
        #expect(pad.string(forKey: "settings.aiProvider") == "deepseek")   // propre à l'appareil
        #expect(padSnippets.all().map(\.id) == ["a"])
        #expect(padWords.entry(for: "swyp") != nil && padWords.entry(for: "camille") != nil)

        // Le téléphone reçoit le mot de l'iPad, puis n'a plus rien de neuf à renvoyer.
        let third = try CloudSync(store: cloud, defaults: phone)
            .sync(lexicon: phoneWords, snippets: phoneSnippets, now: Date(timeIntervalSince1970: 300))
        #expect(third.received != nil && !third.sent)
        #expect(phoneWords.entry(for: "camille") != nil)
        #expect(phone.string(forKey: "settings.aiProvider") == "claude")
    }

    @Test func rienDeNeufRienEnvoye() throws {
        let cloud = MemoryCloud()
        let defaults = makeDefaults()
        defaults.set(true, forKey: "settings.swipe")
        let sync = CloudSync(store: cloud, defaults: defaults)
        #expect(try sync.send(lexicon: nil, snippets: nil))
        let writes = cloud.writes
        #expect(try !sync.send(lexicon: nil, snippets: nil))
        #expect(cloud.writes == writes)
        // Sa propre version n'est jamais « reçue ».
        #expect(try sync.receive(lexicon: nil, snippets: nil) == nil)
        defaults.set(false, forKey: "settings.swipe")
        #expect(try sync.send(lexicon: nil, snippets: nil))
    }

    @Test func gardeLesMotsLesPlusUtilisesSiTropGros() throws {
        let lexicon = try PersonalLexicon(url: nil)
        let letters = Array("abcdefghijkl")
        lexicon.merge(.init(words: letters.indices.map { .init(word: "mot\(letters[$0])", count: $0 + 1, accepted: false) },
                            bigrams: []))
        let data = try SwypBackup.export(defaults: makeDefaults(), lexicon: lexicon, snippets: nil, wordLimit: 5)
        let target = try PersonalLexicon(url: nil)
        _ = try SwypBackup.restore(data, defaults: makeDefaults(), lexicon: target, snippets: nil)
        #expect(target.snapshot().words.count == 5)
        #expect(target.entry(for: "motl") != nil && target.entry(for: "mota") == nil)
    }
}
