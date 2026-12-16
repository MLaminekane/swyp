import CoreGraphics
import Testing
@testable import SharedKit

/// Clavier iPhone réel (positions calculées par KeyboardGeometry).
private func keyboard(_ layout: KeyboardLayoutType) -> SwipeKeyboard {
    let rows = LayoutProvider.rows(layout: layout, mode: .letters, device: .phone, showsGlobeKey: false)
    let geometry = KeyboardGeometry(rows: rows, size: CGSize(width: 390, height: 216),
                                    metrics: .standard(device: .phone, landscape: false))
    return SwipeKeyboard(geometry: geometry)
}

/// Tracé simulé : chemin idéal du mot avec une ondulation lente, comme un vrai doigt
/// qui ne passe jamais exactement au centre des touches.
func simulatedPath(for word: String, on keyboard: SwipeKeyboard, wobble: CGFloat = 5) -> [CGPoint] {
    guard let keys = keyboard.keySequence(for: word) else { return [] }
    let ideal = keys.compactMap { keyboard.centers[$0] }
    return SwipeGeometry.resample(ideal, count: 70).enumerated().map { index, point in
        let i = CGFloat(index)
        return CGPoint(x: point.x + sin(i * 0.25) * wobble, y: point.y + cos(i * 0.35) * wobble)
    }
}

struct SwipeGeometryTests {
    @Test func reechantillonnage() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let sampled = SwipeGeometry.resample(points, count: 11)
        #expect(sampled.count == 11)
        #expect(sampled.first == CGPoint(x: 0, y: 0))
        #expect(abs(sampled[5].x - 50) < 0.01)
        #expect(abs(sampled.last!.x - 100) < 0.01)
    }

    @Test func sequenceDeTouches() {
        let azerty = keyboard(.azerty)
        #expect(azerty.keySequence(for: "hello") == ["h", "e", "l", "o"])   // « ll » fusionné
        #expect(azerty.keySequence(for: "j'ai") == ["j", "a", "i"])         // apostrophe ignorée
        #expect(azerty.keySequence(for: "été") == ["e", "t", "e"])           // accents ramenés à la base
        #expect(azerty.keySequence(for: "cœur") == ["c", "o", "e", "u", "r"])
        #expect(keyboard(.qwertz).keySequence(for: "über") == ["ü", "b", "e", "r"])   // touche ü existante
    }
}

struct SwipeRecognizerTests {
    private let lexicon: [SwipeWord] = [
        SwipeWord(text: "hello", frequency: 0.001), SwipeWord(text: "help", frequency: 0.0008),
        SwipeWord(text: "hell", frequency: 0.0003), SwipeWord(text: "ho", frequency: 0.00005),
        SwipeWord(text: "halo", frequency: 0.0001), SwipeWord(text: "hollow", frequency: 0.00002),
        SwipeWord(text: "jello", frequency: 0.00001),
    ]

    private func best(_ word: String, layout: KeyboardLayoutType = .qwerty, words: [SwipeWord]? = nil) -> String? {
        let board = keyboard(layout)
        let index = SwipeIndex(words: words ?? lexicon, keyboard: board)
        return index.candidates(for: simulatedPath(for: word, on: board), limit: 3) { _ in 0 }.first?.text
    }

    @Test(arguments: ["hello", "help", "hell", "ho", "halo"])
    func reconnaitLeMotTrace(word: String) {
        #expect(best(word) == word)
    }

    @Test func azertyFrancais() {
        let words = [SwipeWord(text: "bonjour", frequency: 0.0005), SwipeWord(text: "bonsoir", frequency: 0.0002),
                     SwipeWord(text: "bon", frequency: 0.002), SwipeWord(text: "jour", frequency: 0.001)]
        #expect(best("bonjour", layout: .azerty, words: words) == "bonjour")
        #expect(best("bonsoir", layout: .azerty, words: words) == "bonsoir")
    }

    @Test func unToucherNestPasUnMot() {
        let board = keyboard(.qwerty)
        let index = SwipeIndex(words: lexicon, keyboard: board)
        let tap = [CGPoint(x: 200, y: 100), CGPoint(x: 202, y: 101)]
        #expect(index.candidates(for: tap, limit: 3) { _ in 0 }.isEmpty)
    }

    @Test func leContexteDepartageDeuxFormesProches() {
        // « hell » et « hello » ont des tracés différents ; « help » et « hello » aussi.
        // On vérifie ici que le contexte peut faire gagner un mot moins fréquent à forme égale.
        let board = keyboard(.qwerty)
        let index = SwipeIndex(words: [SwipeWord(text: "tie", frequency: 0.001), SwipeWord(text: "toe", frequency: 0.0001)],
                               keyboard: board)
        // Tracé ambigu : passe entre « i » et « o ».
        let t = board.centers["t"]!, i = board.centers["i"]!, o = board.centers["o"]!, e = board.centers["e"]!
        let middle = CGPoint(x: (i.x + o.x) / 2, y: i.y)
        let path = SwipeGeometry.resample([t, middle, e], count: 50)
        let neutral = index.candidates(for: path, limit: 2) { _ in 0 }.first?.text
        let withContext = index.candidates(for: path, limit: 2) { $0 == "toe" ? 0.5 : 0 }.first?.text
        #expect(neutral == "tie")
        #expect(withContext == "toe")
    }
}

/// Reconnaissance avec le vrai vocabulaire (25 000 mots) : mesure de qualité.
@MainActor
struct SwipeRealVocabularyTests {
    private final class NoSpellChecker: SpellChecking {
        func isValid(_ word: String, language: Language) -> Bool { true }
        func guesses(for word: String, language: Language) -> [String] { [] }
    }

    private func recognize(_ word: String, layout: KeyboardLayoutType, language: Language,
                           after previous: String = "") -> [String] {
        let engine = SuggestionEngine(personal: nil, spellChecker: NoSpellChecker())
        let board = keyboard(layout)
        let context = Tokenizer.context(before: previous, language: language)
        return engine.swipeCandidates(path: simulatedPath(for: word, on: board), keyboard: board,
                                      context: context, language: language)
    }

    @Test(arguments: ["bonjour", "merci", "maison", "aujourd'hui", "travailler", "demain", "j'ai", "c'est"])
    func motsFrancais(word: String) {
        let result = recognize(word, layout: .azerty, language: .french)
        #expect(result.first == word, "\(word) → \(result)")
    }

    @Test(arguments: ["hello", "thanks", "tomorrow", "people", "because", "something"])
    func motsAnglais(word: String) {
        let result = recognize(word, layout: .qwerty, language: .english)
        #expect(result.first == word, "\(word) → \(result)")
    }

    @Test func leContexteAide() {
        let result = recognize("suis", layout: .azerty, language: .french, after: "Je ")
        #expect(result.first == "suis", "\(result)")
    }
}

extension SwipeRealVocabularyTests {
    @Test func premierMotBilingue() {
        #expect(recognize("hello", layout: .azerty, language: .french).first == "hello")
        #expect(recognize("bonjour", layout: .qwerty, language: .english).first == "bonjour")
    }

    @Test func tracesDecales() {
        let engine = SuggestionEngine(personal: nil, spellChecker: NoSpellChecker())
        for language in Language.allCases {
            let board = keyboard(.standard(for: language))
            let words = language == .spanish
                ? ["gracias", "mañana", "trabajo", "siempre", "noche", "pero", "cuando", "tiempo", "amigos", "trabajar"]
                : language == .french
                ? ["bonjour", "demain", "merci", "maison", "salut", "soir", "avec", "pour", "mais", "travailler", "toujours", "encore"]
                : ["thanks", "hello", "because", "tomorrow", "people", "with", "could", "about", "would", "today", "sometimes", "work"]
            let context = Tokenizer.context(before: "", language: language)
            for word in words {
                let path = simulatedPath(for: word, on: board, wobble: 12).enumerated().map { i, p in
                    CGPoint(x: p.x + 11 + (i % 2 == 0 ? 5 : -5), y: p.y - 9)
                }
                let matches = engine.swipeCandidates(path: path, keyboard: board, context: context, language: language)
                #expect(matches.first?.lowercased() == word, "\(word) → \(matches)")
            }
        }
    }
}
