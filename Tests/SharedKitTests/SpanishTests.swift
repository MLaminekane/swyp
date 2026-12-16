import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import SharedKit

@MainActor
struct SpanishTests {
    private final class FakeSpellChecker: SpellChecking {
        func isValid(_ word: String, language: Language) -> Bool { !["adios", "llamame"].contains(word) }
        func guesses(for word: String, language: Language) -> [String] { [] }
    }

    private func engine(_ languages: [Language]) -> SuggestionEngine {
        let engine = SuggestionEngine(personal: nil, spellChecker: FakeSpellChecker())
        engine.languages = languages
        return engine
    }

    private func context(_ text: String) -> TypingContext { Tokenizer.context(before: text, language: .spanish) }

    @Test(arguments: [[Language.spanish, .english], [.spanish, .english, .french]])
    func accentsAutomatiques(languages: [Language]) {
        let engine = engine(languages)
        for (typed, expected) in ["tambien": "también", "dia": "día", "ano": "año", "manana": "mañana", "mas": "más",
                                  "aqui": "aquí", "cancion": "canción", "nino": "niño", "adios": "adiós", "llamame": "llámame"] {
            #expect(engine.autocorrection(for: context(typed), language: .spanish)?.text == expected, "\(typed)")
        }
        // Les deux formes sont courantes : on ne choisit pas à la place de l'utilisateur.
        for word in ["que", "como", "si", "el", "tu", "esta", "solo", "hola", "hello", "entro", "termino"] {
            #expect(engine.autocorrection(for: context(word), language: .spanish) == nil, "\(word)")
        }
    }

    /// Le vrai correcteur d'iOS, s'il connaît l'espagnol sur cet appareil.
    @Test func correcteurDuSysteme() {
        guard UITextChecker.availableLanguages.contains(where: { $0.hasPrefix("es") }) else { return }
        let engine = SuggestionEngine(personal: nil, spellChecker: SystemSpellChecker())
        engine.languages = [.spanish, .english]
        for (typed, expected) in ["adios": "adiós", "arabe": "árabe", "trabjo": "trabajo"] {
            #expect(engine.autocorrection(for: context(typed), language: .spanish)?.text == expected, "\(typed)")
        }
        #expect(engine.autocorrection(for: context("entro"), language: .spanish) == nil)
    }

    @Test func predictions() {
        let engine = engine([.spanish, .english])
        let next = engine.suggestions(for: context("Muchas "), language: .spanish, autocorrect: false)
        #expect(next.suggestions.contains { $0.text == "gracias" }, "\(next.suggestions.map(\.text))")
        let prefix = engine.suggestions(for: context("buenos d"), language: .spanish, autocorrect: false)
        #expect(prefix.suggestions.contains { $0.text == "días" }, "\(prefix.suggestions.map(\.text))")
    }

    @Test func signesOuvrants() {
        #expect(context("¿").isSentenceStart)
        #expect(context("Bien. ¡").isSentenceStart)
        #expect(!context("Hola, ¿").isSentenceStart)
        #expect(context("¿Cómo es").previousWords == ["<s>", "cómo"])
    }

    private func board(_ layout: KeyboardLayoutType) -> SwipeKeyboard {
        let rows = LayoutProvider.rows(layout: layout, mode: .letters, device: .phone, showsGlobeKey: false)
        let metrics = KeyMetrics.standard(device: .phone, landscape: false, width: 402)
        return SwipeKeyboard(geometry: KeyboardGeometry(
            rows: rows, size: CGSize(width: 402, height: metrics.rowHeight * 4), metrics: metrics))
    }

    /// Tracé décalé et tremblé, comme un doigt.
    private func path(_ word: String, on board: SwipeKeyboard) -> [CGPoint] {
        let centers = (board.keySequence(for: word) ?? []).compactMap { board.centers[$0] }
        var points: [CGPoint] = []
        for (a, b) in zip(centers, centers.dropFirst()) {
            for step in 0..<10 {
                let t = CGFloat(step) / 10
                let shake: CGFloat = step % 2 == 0 ? 4 : -4
                points.append(CGPoint(x: a.x + (b.x - a.x) * t + 6 + shake, y: a.y + (b.y - a.y) * t - 5))
            }
        }
        return points + centers.suffix(1)
    }

    @Test(arguments: [KeyboardLayoutType.spanish, .qwerty])
    func swipe(layout: KeyboardLayoutType) {
        let engine = engine([.spanish, .english])
        let board = board(layout)
        for word in ["hola", "gracias", "mañana", "español", "siempre", "trabajo", "también", "quiero", "noche", "amigos"] {
            let found = engine.swipeCandidates(path: path(word, on: board), keyboard: board,
                                               context: context("Pero "), language: .spanish)
            #expect(found.first == word, "\(word) → \(found)")
        }
    }

    @Test func detection() {
        let detector = LanguageDetector()
        let all: [Language] = [.french, .english, .spanish]
        #expect(detector.detect(in: "hola muchas gracias", current: .french, among: all) == .spanish)
        #expect(detector.detect(in: "quiero hacer una pregunta", current: .english, among: [.english, .spanish]) == .spanish)
        #expect(detector.detect(in: "thank you", current: .spanish, among: all) == .english)
        #expect(detector.detect(in: "je suis", current: .spanish, among: all) == .french)
        // Espagnol désactivé : jamais choisi.
        #expect(detector.detect(in: "hola muchas gracias", current: .french) != .spanish)
        // Mots partagés par le français et l'espagnol.
        #expect(detector.detect(in: "tu es", current: .french, among: all) == .french)
        for text in ["je pense que tu es en retard", "il va à Paris avec une amie", "on se voit demain matin"] {
            #expect(detector.detect(in: text, current: .french, among: all) == .french, "\(text)")
        }
    }

    @Test func disposition() {
        let letters = LayoutProvider.rows(layout: .spanish, mode: .letters, device: .phone, showsGlobeKey: false)
        #expect(letters[1].last?.kind == .character("ñ"))
        let numbers = LayoutProvider.rows(layout: .spanish, mode: .numbers, device: .phone, showsGlobeKey: false)
        #expect(numbers[2].contains { $0.kind == .character("¿") } && numbers[2].contains { $0.kind == .character("¡") })
        #expect(AccentMap.variants(for: "a", uppercase: true, language: .spanish).first == "Á")
        #expect(AccentMap.variants(for: "a", uppercase: false, language: .spanish).contains("à"))
        #expect(AccentMap.variants(for: "a", uppercase: false).first == "à")
    }

    @Test func languesParDefaut() {
        func defaults(_ interface: Language, _ preferred: [String]) -> [Language] {
            AppLanguage.defaultTypingLanguages(interface: interface, preferred: preferred)
        }
        #expect(defaults(.french, ["fr-CA"]) == [.french, .english])
        #expect(defaults(.english, ["en-US"]) == [.english, .french])
        #expect(defaults(.spanish, ["es-MX"]) == [.spanish, .english])
        #expect(defaults(.english, ["en-US", "es-419"]) == [.english, .french, .spanish])
    }

    @Test func reglage() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        var settings = KeyboardSettings()
        settings.languages = [.french]
        settings.setLanguage(.spanish, active: true)
        settings.setLanguage(.french, active: false)
        settings.setLanguage(.spanish, active: false)   // la dernière langue reste
        settings.layout = .spanish
        store.save(settings)
        #expect(store.load().languages == [.spanish] && store.load().layout == .spanish)
    }

    @Test func consignesIA() {
        let text = "¿Podrías enviarme el documento mañana por la mañana? Lo necesito para la reunión."
        #expect(AIRequest.toneLanguage(.fix, text: text) == .spanish)
        for action in [AIAction.fix, .summarize, .improve, .rephrase, .shorten, .formal, .friendly] {
            #expect(AIRequest.userMessage(action: action, text: text).contains("español")
                    || action == .fix && AIRequest.userMessage(action: action, text: text).contains("ortografía"))
            #expect(AIRequest.toneInstructions(action, language: .spanish, preferences: "Breve").contains("Breve"))
        }
        #expect(AIRequest.userMessage(action: .translateSpanish, text: "Hello").contains("natural Spanish"))
    }

    @Test func emojisEnEspagnol() throws {
        let catalog = try #require(EmojiCatalog.bundled())
        #expect(catalog.search("corazon", language: .spanish).prefix(5).contains { $0.value == "❤️" })
        #expect(catalog.search("perro", language: .spanish).prefix(5).contains { $0.value == "🐶" })
    }

    /// Chaque texte a sa traduction, et les variables proposées sont reconnues.
    @Test func interface() throws {
        let path = try #require(AppLanguage.bundle.path(forResource: "es", ofType: "lproj"))
        let spanish = try #require(Bundle(path: path))
        for (key, expected) in ["Presse-papiers": "Portapapeles", "undo": "Deshacer", "retour": "intro"] {
            #expect(spanish.localizedString(forKey: key, value: nil, table: nil) == expected)
        }
        for token in ["{date}", "{heure}", "{presse-papiers}", "{curseur}"] {
            let name = spanish.localizedString(forKey: token, value: nil, table: nil)
            #expect(SnippetRenderer.render("a" + name + "b", clipboard: "x").text != "a" + name + "b", "\(name)")
        }
    }
}
