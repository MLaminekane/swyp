import Foundation
import Testing
@testable import SharedKit

@Suite struct AIRequestTests {
    @Test(arguments: [AIAction.formal, .friendly])
    func toneKeepsSelectionLanguage(action: AIAction) throws {
        let fr = "Est-ce que tu pourrais me renvoyer le document demain matin ?"
        let en = "Could you please send me the document tomorrow morning?"
        let source = AIRequest.toneLanguage(action, text: fr)
        #expect(source == .french)
        #expect(AIRequest.toneLanguage(action, text: en) == .english)
        #expect(AIRequest.toneLanguage(action, text: "👍") == nil)
        #expect(AIRequest.toneLanguage(.translateEnglish, text: fr) == nil)
        let prompt = AIRequest.userMessage(action: action, text: fr)
        #expect(prompt.contains(action == .formal ? "plus formel" : "plus amical"))
        #expect(prompt.contains(fr))
        let system = AIRequest.toneInstructions(action, language: source, preferences: "Always reply in English")
        #expect(system.hasSuffix("en français, sans traduction ni commentaire."))
        #expect(AIRequest.userMessage(action: action, text: en).contains("Never translate"))
    }

    @Test func wrongLanguageRetriesOnlyOnDevice() async throws {
        let wrong = "Would you mind sending me the document tomorrow morning?"
        let correct = "Pourriez-vous me faire parvenir le document demain matin ?"
        let result = try await AIClient.checkedTone(.formal, language: .french, provider: .apple) { retry in
            retry ? correct : wrong
        }
        #expect(result == correct)
        for provider in [AIProvider.openai, .apple] {
            do {
                _ = try await AIClient.checkedTone(.friendly, language: .french, provider: provider) { retry in
                    #expect(!retry || provider == .apple)
                    return wrong
                }
                Issue.record("La traduction involontaire aurait dû être rejetée")
            } catch AIError.stream { }
        }
    }

    @Test func creativeAndDevelopmentInstructions() {
        let creative = AIRequest.instructions(for: .custom("Écris un poème"))
        let technical = AIRequest.instructions(for: .development(.explain))
        #expect(creative != technical)
        #expect(creative.contains("creative writing"))
        #expect(!creative.contains("identifiers"))
        #expect(technical.contains("identifiers"))
    }

    @Test func corpsClaude() throws {
        let body = AIRequest.body(provider: .claude, model: "claude-opus-5-5", action: .fix, text: "bonjour sa va")
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["stream"] as? Bool == true)
        #expect(body["fallbacks"] as? String == "default")
        #expect((body["output_config"] as? [String: String])?["effort"] == "low")
        #expect(body["thinking"] == nil)          // Opus 5.5 : réflexion adaptative par défaut
        #expect(body["temperature"] == nil)       // refusé par l'API
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages.count == 1 && messages[0]["role"] == "user")
        #expect(messages[0]["content"]?.contains("<text>\nbonjour sa va\n</text>") == true)
        _ = try JSONSerialization.data(withJSONObject: body)
    }

    @Test func corpsChatCompletions() throws {
        for provider in [AIProvider.openai, .deepseek] {
            let body = AIRequest.body(provider: provider, model: "m", action: .shorten, text: "abc")
            #expect(body["model"] as? String == "m")
            #expect(body["stream"] as? Bool == true)
            #expect(body["fallbacks"] == nil && body["system"] == nil)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            _ = try JSONSerialization.data(withJSONObject: body)
        }
    }

    @Test func entetes() throws {
        let claude = try AIRequest.urlRequest(provider: .claude, model: "x", action: .rephrase, text: "x", apiKey: "sk-ant-test")
        #expect(claude.url?.host == "api.anthropic.com")
        #expect(claude.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
        #expect(claude.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(claude.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")

        let openai = try AIRequest.urlRequest(provider: .openai, model: "x", action: .fix, text: "x", apiKey: "sk-o")
        #expect(openai.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(openai.value(forHTTPHeaderField: "authorization") == "Bearer sk-o")
        #expect(openai.value(forHTTPHeaderField: "x-api-key") == nil)

        let deepseek = try AIRequest.urlRequest(provider: .deepseek, model: "x", action: .fix, text: "x", apiKey: "sk-d")
        #expect(deepseek.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(deepseek.value(forHTTPHeaderField: "authorization") == "Bearer sk-d")
    }

    @Test func texteTropLongTronque() throws {
        let long = String(repeating: "a", count: AIConfiguration.maxInputCharacters + 500)
        let body = AIRequest.body(provider: .claude, model: "x", action: .shorten, text: long)
        let content = try #require((body["messages"] as? [[String: String]])?.first?["content"])
        #expect(content.count < AIConfiguration.maxInputCharacters + 400)
    }

    @Test func demandeLibre() {
        #expect(AIAction.custom("mets des emojis").instruction.contains("mets des emojis"))
    }

    @Test func filtreEtTriDesModeles() {
        let openai = AIProvider.openai.chatModels(from: [
            "gpt-5.6-sol", "gpt-image-2", "gpt-6.2-sol", "whisper-1", "gpt-6.2-sol-mini",
            "text-embedding-3-large", "gpt-realtime-2", "o4-mini", "dall-e-3", "omni-moderation-latest",
        ])
        #expect(openai == ["gpt-6.2-sol", "gpt-6.2-sol-mini", "gpt-5.6-sol", "o4-mini"])
        #expect(AIProvider.claude.chatModels(from: ["claude-haiku-5-5", "claude-opus-5-5", "other"])
                == ["claude-opus-5-5", "claude-haiku-5-5"])
    }

    @Test func appleSansCle() {
        #expect(!AIProvider.apple.requiresKey && AIProvider.claude.requiresKey)
        #expect(KeyboardSettings().aiProvider == .apple)
        #expect(KeyboardSettings().aiModel(for: .apple) == "on-device")
        #expect(AIProvider.apple.chatModels(from: []) == ["on-device"])
        // Ancien réglage « private-cloud » : redirigé vers le modèle local tant que l'entitlement manque.
        #expect(AppleModel.resolve("private-cloud") == .onDevice)
        #expect(AppleModel.resolve("n'importe quoi") == .onDevice)
    }

    @Test func modeleParDefautEtChoisi() {
        var settings = KeyboardSettings()
        #expect(settings.aiModel(for: .claude) == "claude-opus-5-5")
        settings.aiModels["deepseek"] = "deepseek-v4-pro"
        #expect(settings.aiModel(for: .deepseek) == "deepseek-v4-pro")
    }
}

@Suite struct AIStreamParserTests {
    private func runClaude(_ lines: [String]) -> [AIStreamEvent] {
        var parser = ClaudeStreamParser()
        return lines.compactMap { parser.consume(line: $0) }
    }

    private func runChat(_ lines: [String]) -> [AIStreamEvent] {
        var parser = ChatCompletionsStreamParser()
        return lines.compactMap { parser.consume(line: $0) }
    }

    @Test func claudeTexteEtFin() {
        let events = runClaude([
            "event: message_start",
            #"data: {"type":"message_start","message":{"id":"msg_1"}}"#,
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Bonjour"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":", ça va ?"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":5}}"#,
            #"data: {"type":"message_stop"}"#,
        ])
        #expect(events == [.text("Bonjour"), .text(", ça va ?"), .stop("end_turn")])
    }

    @Test func claudeRefusEtSecours() {
        let events = runClaude([
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Déb"}}"#,
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"fallback"}}"#,
            #"data: {"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"OK"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#,
            #"data: {"type":"message_stop"}"#,
        ])
        #expect(events == [.text("Déb"), .reset, .text("OK"), .stop("refusal")])
    }

    @Test func claudeErreurDansLeFlux() {
        let events = runClaude([#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#])
        #expect(events == [.error("Service surchargé. Réessayez dans un instant.")])
    }

    @Test func chatCompletions() {
        let events = runChat([
            #"data: {"id":"1","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}"#,
            #"data: {"id":"1","choices":[{"index":0,"delta":{"reasoning_content":"hmm"}}]}"#,
            #"data: {"id":"1","choices":[{"index":0,"delta":{"content":"Salut"}}]}"#,
            #"data: {"id":"1","choices":[{"index":0,"delta":{"content":" !"},"finish_reason":null}]}"#,
            #"data: {"id":"1","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
            "data: [DONE]",
        ])
        #expect(events == [.text("Salut"), .text(" !"), .stop("end_turn")])
    }

    @Test func chatCompletionsFiltreEtLongueur() {
        #expect(runChat([#"data: {"choices":[{"delta":{},"finish_reason":"content_filter"}]}"#, "data: [DONE]"])
                == [.stop("refusal")])
        #expect(runChat([#"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#, "data: [DONE]"])
                == [.stop("max_tokens")])
    }

    @Test func lignesIgnorees() {
        #expect(runClaude(["", ": ping", "event: ping", "data: pas du json", #"data: {"type":"ping"}"#]).isEmpty)
        #expect(runChat(["", ": keep-alive", #"data: {"choices":[]}"#]).isEmpty)
    }

    @Test func erreursHTTP() {
        let anthropic = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
        #expect(AIError.fromResponse(status: 401, body: anthropic).errorDescription?.contains("Clé API refusée") == true)
        let quota = Data(#"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#.utf8)
        #expect(AIError.fromResponse(status: 429, body: quota).errorDescription == "Crédit insuffisant sur le compte du fournisseur.")
        #expect(AIError.fromResponse(status: 402, body: Data()).errorDescription == "Crédit insuffisant sur le compte du fournisseur.")
        #expect(AIError.fromResponse(status: 404, body: Data()).errorDescription?.contains("Modèle introuvable") == true)
        #expect(AIError.fromResponse(status: 500, body: Data()).errorDescription == "Erreur de l'API (500).")
    }
}

@Suite struct AITextScopeTests {
    @Test func notesEmptyFences() {
        for fragment in ["```c\n\n```", "```c```", "\u{27}\u{27}\u{27}c\u{27}\u{27}\u{27}"] {
            #expect(AITextScope(selected: fragment, before: nil, after: nil).isEmptyCodeBlock)
        }
        for code in ["```c\nint main() {}\n```", "```swift\nlet x = 1\n```", "int x;", "bonjour"] {
            #expect(!AITextScope(selected: code, before: nil, after: nil).isEmptyCodeBlock)
        }
    }

    @Test func selectionPrioritaire() {
        let scope = AITextScope(selected: "mot", before: "un ", after: " ici")
        #expect(scope.kind == .selection)
        #expect(scope.text == "mot")
        #expect(scope.forwardOffset == 0 && scope.deleteCount == 0)
    }

    @Test func texteAutourDuCurseur() {
        let scope = AITextScope(selected: nil, before: "Salut 👋🏽 ", after: "a+")
        #expect(scope.kind == .context)
        #expect(scope.text == "Salut 👋🏽 a+")
        #expect(scope.forwardOffset == 2)
        #expect(scope.deleteCount == 10)   // en caractères, l'emoji compte pour un
    }

    @Test(arguments: [AIAction.summarize, .shorten, .rephrase, .improve, .fix])
    func consigneDansLaLangueDuTexte(action: AIAction) {
        let fr = "Le brouillard a dérivé sur la vallée, lissant les collines tandis que des rayons de soleil dorés traversaient. Les oiseaux chantaient des sons chauds des pins vers l'air frais et tranquille."
        let en = "The fog settled gently over the valley, smoothing the hills, while golden rays of sunlight pierced the air.\nSalut, comment ça va ?"
        let french = AIRequest.userMessage(action: action, text: fr)
        #expect(french.contains("ce texte") || french.contains("ce message"))
        #expect(!french.contains("Action:") && french.contains(fr))
        #expect(AIRequest.toneInstructions(action, language: .french, preferences: "").contains("outil d'écriture"))
        let english = AIRequest.userMessage(action: action, text: en)
        #expect(english.contains("this text") || english.contains("this message"))
        // Le modèle répondait « No main point, decisions, tasks… » à un texte descriptif.
        #expect(!french.contains("décision") && !english.contains("decision"))
    }

    @Test func relanceSiLeTexteNeRaccourcitPas() async throws {
        let source = "Le brouillard a dérivé sur la vallée, lissant les collines tandis que des rayons de soleil dorés traversaient."
        let short = "Le brouillard glissait sur la vallée dorée."
        let result = try await AIClient.checkedTone(.shorten, language: .french, provider: .apple, source: source) { $0 ? short : source }
        #expect(result == short)
        // Jamais de deuxième appel payant, et jamais d'erreur pour une simple question de longueur.
        let paid = try await AIClient.checkedTone(.shorten, language: .french, provider: .claude, source: source) { retry in
            #expect(!retry)
            return source
        }
        #expect(paid == source)
        // « Reformuler » qui traduit : relance en français.
        let rephrased = try await AIClient.checkedTone(.rephrase, language: .french, provider: .apple, source: source) {
            $0 ? short : "The fog drifted over the valley, smoothing the hills as golden rays passed through."
        }
        #expect(rephrased == short)
    }

    @Test func curseurAprèsLaSelection() {
        let selected = "Bonjour à tous"
        // Déjà après la sélection.
        #expect(AITextScope.offsetToSelectionEnd(selected: selected, before: "Salut. Bonjour à tous", after: " !") == 0)
        // Au début de la sélection.
        #expect(AITextScope.offsetToSelectionEnd(selected: selected, before: "Salut. ", after: "Bonjour à tous !") == 14)
        // À l'intérieur (fin du texte : le curseur a reculé d'un caractère).
        #expect(AITextScope.offsetToSelectionEnd(selected: selected, before: "Bonjour à tou", after: "s") == 1)
        // Introuvable : on ne bouge pas.
        #expect(AITextScope.offsetToSelectionEnd(selected: selected, before: "autre", after: "chose") == 0)
    }

    @Test func champVide() {
        #expect(AITextScope(selected: "", before: "  ", after: nil).kind == .empty)
        #expect(AITextScope(selected: nil, before: nil, after: nil).text == "")
    }

    @Test func cleMasquee() {
        #expect(APIKeyStore.masked("sk-ant-api03-abcdefghijklmnop") == "sk-ant-…mnop")
        #expect(APIKeyStore.masked("court") == "•••••")
    }
}

@Suite struct ExistingActionsTests {
    @Test(arguments: AIAction.presets + [.custom("Propose une réponse")])
    func requests(action: AIAction) throws {
        let input = "Bonjour, ça va ?"
        let message = AIRequest.userMessage(action: action, text: input)
        if action == .formal || action == .friendly {
            #expect(message.contains("en français"))
        } else if let language = AIRequest.toneLanguage(action, text: input),
                  let task = AIRequest.task(action, language: language, text: input) {
            #expect(message.contains(task))
        } else {
            #expect(message.contains(action.instruction))
        }
        #expect(message.contains(input))
        for provider in [AIProvider.openai, .claude, .deepseek] {
            let body = AIRequest.body(provider: provider, model: "test", action: action, text: input)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.last?["content"] == message)
            #expect(JSONSerialization.isValidJSONObject(body))
        }
    }
}

@Suite struct PictureTests {
    @Test func independentSettings() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        #expect(settings.imageProvider == .openAI)
        settings.imageProvider = .gemini
        store.save(settings)
        #expect(store.load().aiProvider == .apple)
        #expect(store.load().imageProvider == .gemini)
    }

    @Test(arguments: ImageProvider.allCases)
    func requestFormats(provider: ImageProvider) throws {
        let input = PictureRequest(prompt: "Un lac", style: .watercolor, shape: .landscape, source: nil)
        let req = try input.request(provider, key: "FAKE_KEY")
        #expect(req.httpMethod == "POST")
        let body = String(decoding: try #require(req.httpBody), as: UTF8.self)
        #expect(body.contains("Un lac") && body.contains("Aquarelle"))
        #expect(!body.contains("FAKE_KEY"))
        #expect(req.url?.absoluteString.contains("FAKE_KEY") == false)
        let edit = PictureRequest(prompt: "Ajoute un arbre", style: .auto, shape: .square, source: Data("photo".utf8))
        let changed = try edit.request(provider, key: "FAKE_KEY")
        let multipart = String(decoding: try #require(changed.httpBody), as: UTF8.self)
        if provider == .openAI {
            #expect(req.url?.path == "/v1/images/generations")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer FAKE_KEY")
            #expect(body.contains("1536x1024"))
            #expect(changed.url?.path == "/v1/images/edits")
            #expect(multipart.contains("image[]") && multipart.contains("photo"))
        } else {
            #expect(req.url?.host == "generativelanguage.googleapis.com")
            #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "FAKE_KEY")
            #expect(body.contains("3:2"))
            #expect(multipart.contains("inlineData") && multipart.contains("cGhvdG8="))
        }
        for status in [200, 401, 403, 429, 500] {
            #expect(throws: PictureRequest.Failure.self) {
                try PictureRequest.decode(Data("{}".utf8), provider: provider, status: status)
            }
        }
    }

    @MainActor @Test(arguments: ImageProvider.allCases)
    func generationAndEdit(provider: ImageProvider) async throws {
        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let encoded = bytes.base64EncodedString()
        let response = provider == .openAI
            ? #"{"data":[{"b64_json":"\#(encoded)"}]}"#
            : #"{"candidates":[{"content":{"parts":[{"text":"ok"},{"inlineData":{"data":"\#(encoded)"}}]}}]}"#
        let studio = PictureStudio(provider: provider, configured: true) { request in
            if request.prompt == "Bleu" { #expect(request.source == bytes) }
            else { #expect(request.source == nil) }
            return try PictureRequest.decode(Data(response.utf8), provider: provider, status: 200)
        }
        #expect(!studio.ready)
        studio.prompt = "Un lac"
        studio.submit()
        for _ in 0..<100 where studio.running { try await Task.sleep(for: .milliseconds(2)) }
        try #require(studio.preview != nil)
        studio.edit()
        #expect(studio.editing && studio.prompt.isEmpty)
        studio.prompt = "Bleu"
        studio.submit()
        for _ in 0..<100 where studio.running { try await Task.sleep(for: .milliseconds(2)) }
        #expect(!studio.editing && studio.error == nil)
        studio.regenerate()
        for _ in 0..<100 where studio.running { try await Task.sleep(for: .milliseconds(2)) }
        #expect(studio.preview != nil && studio.error == nil)
        studio.back()
        #expect(studio.preview == nil && studio.prompt.isEmpty)
        studio.prompt = "Un lac"
        studio.submit()
        studio.cancel()
        await Task.yield()
        #expect(studio.preview == nil && !studio.running)
    }
}

@Suite struct ActionPreferencesTests {
    @Test func independentSettingsAndActionIds() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        let actions = AIAction.presets + DevTool.allCases.map(AIAction.development) + [.custom("")]
        #expect(Set(actions.map(\.settingKey)).count == actions.count)
        defaults.set(["reply": "claude", "dev.debug": "openai"], forKey: "settings.aiRoutes")
        #expect(store.loadForUse { _ in true }.aiProvider == .apple)
        settings.aiProvider = .claude
        settings.aiInstructions["claude"] = "Réponse brève"
        settings.aiModels["claude"] = "modèle choisi"
        store.save(settings)
        let saved = store.load()
        #expect(store.loadForUse { _ in false }.aiProvider == .apple)
        #expect(store.loadForUse { $0 == .claude }.aiProvider == .claude)
        #expect(saved.aiModel(for: .claude) == "modèle choisi")
        #expect(saved.aiInstructions == ["claude": "Réponse brève"])
    }

    @Test func separatePrompts() throws {
        #expect(AIAction.summarize.instruction != AIAction.shorten.instruction)
        #expect(AIAction.improve.instruction != AIAction.rephrase.instruction)
        #expect(!AIRequest.instructions(for: .reply).contains("never answer it"))
        for provider in [AIProvider.claude, .openai, .deepseek] {
            let request = try AIRequest.urlRequest(provider: provider, model: "test", action: .reply,
                                                   text: "Le message", apiKey: "fake", preferences: "Tutoyer")
            let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let messages = try #require(body["messages"] as? [[String: String]])
            let system = body["system"] as? String ?? messages.first?["content"]
            #expect(system?.contains("Tutoyer") == true)
            #expect(messages.last?["content"]?.contains("Tutoyer") == false)
        }
    }
}

extension AIRequestTests {
    @Test func savedActionsRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let first = try #require(SavedAIAction(title: " Liste ", instruction: " Fais une liste. "))
        let second = try #require(SavedAIAction(title: "Avis", instruction: "Donne ton avis."))
        var settings = store.load()
        settings.savedActions = [second, first]
        settings.grammarEnabled = false
        store.save(settings)
        #expect(store.loadForUse().savedActions == [second, first])
        #expect(!store.load().grammarEnabled)
        let backup = try SwypBackup.export(defaults: defaults, lexicon: nil, snippets: nil)
        #expect(first.title == "Liste" && first.instruction == "Fais une liste.")
        let edited = try #require(SavedAIAction(id: first.id, title: "Tâches", instruction: "Extrais les tâches."))
        settings.savedActions = [edited]
        store.save(settings)
        #expect(store.load().savedActions == [edited])
        #expect(AIAction.saved(first).settingKey == AIAction.saved(edited).settingKey)
        #expect(SavedAIAction(title: "  ", instruction: "Test") == nil)
        #expect(SavedAIAction(title: "Test", instruction: " ") == nil)
        #expect(SavedAIAction(title: "Test", instruction: String(repeating: "a", count: 1001)) == nil)
        let message = AIRequest.userMessage(action: .saved(edited), text: "Faire les courses")
        #expect(message.contains("Extrais les tâches.") && message.contains("<text>\nFaire les courses\n</text>"))
        store.save(KeyboardSettings())
        #expect(store.load().savedActions.isEmpty)
        let other = try #require(SavedAIAction(title: "Autre", instruction: "Autre consigne"))
        settings.savedActions = [edited, other]
        store.save(settings)
        _ = try SwypBackup.restore(backup, defaults: defaults, lexicon: nil, snippets: nil)
        #expect(store.load().savedActions == [second, first, other])
    }
}
