import Foundation

/// Un emoji du catalogue (forme de base, sans teint).
public struct Emoji: Identifiable, Hashable, Sendable {
    public let id: Int
    public let value: String
    public let category: EmojiCategory
    /// Les 5 variantes de teint (clair → foncé), vide si l'emoji n'en a pas.
    public let skinTones: [String]
}

public enum EmojiCategory: String, CaseIterable, Sendable {
    case recents, smileys, nature, food, activities, travel, objects, symbols, flags

    /// Icône SF Symbols de l'onglet.
    public var symbol: String {
        switch self {
        case .recents: "clock"
        case .smileys: "face.smiling"
        case .nature: "pawprint"
        case .food: "fork.knife"
        case .activities: "soccerball"
        case .travel: "car"
        case .objects: "lightbulb"
        case .symbols: "heart"
        case .flags: "flag"
        }
    }

    public var title: String {
        switch self {
        case .recents: tr("Récents")
        case .smileys: tr("Émoticônes et personnes")
        case .nature: tr("Animaux et nature")
        case .food: tr("Nourriture et boissons")
        case .activities: tr("Activités")
        case .travel: tr("Voyages et lieux")
        case .objects: tr("Objets")
        case .symbols: tr("Symboles")
        case .flags: tr("Drapeaux")
        }
    }
}

/// Catalogue Unicode (généré par Tools/build_emoji_data.py), chargé à la première ouverture du panneau.
/// `@unchecked Sendable` : construit hors du thread principal puis utilisé uniquement depuis le main actor.
public final class EmojiCatalog: @unchecked Sendable {
    public let emojis: [Emoji]
    private let keywords: [Language: [String]]
    private var searchIndex: [Language: [[String]]] = [:]

    /// Version Emoji affichable par la version d'iOS : au-delà, les emojis seraient des carrés vides.
    public static var supportedVersion: Double {
        if #available(iOS 26.4, *) { 17.0 }
        else if #available(iOS 18.4, *) { 16.0 }
        else if #available(iOS 17.4, *) { 15.1 }
        else { 15.0 }
    }

    private struct File: Decodable {
        struct Entry: Decodable {
            let e: String
            let c: Int
            let v: Double
            let t: [String]?
        }
        let categories: [String]
        let emojis: [Entry]
        let keywords: [String: [String]]
    }

    init(data: Data, maxVersion: Double) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        var emojis: [Emoji] = []
        var keywords: [Language: [String]] = [:]
        for (index, entry) in file.emojis.enumerated() where entry.v <= maxVersion {
            guard file.categories.indices.contains(entry.c),
                  let category = EmojiCategory(rawValue: file.categories[entry.c]) else { continue }
            emojis.append(Emoji(id: emojis.count, value: entry.e, category: category, skinTones: entry.t ?? []))
            for language in Language.allCases {
                keywords[language, default: []].append(file.keywords[language.rawValue]?[index] ?? "")
            }
        }
        self.emojis = emojis
        self.keywords = keywords
    }

    public static func bundled(maxVersion: Double = supportedVersion) -> EmojiCatalog? {
        guard let url = Bundle(for: EmojiCatalog.self).url(forResource: "emoji", withExtension: "json", subdirectory: "Emoji"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? EmojiCatalog(data: data, maxVersion: maxVersion)
    }

    public func emojis(in category: EmojiCategory) -> [Emoji] {
        emojis.filter { $0.category == category }
    }

    /// Retrouve l'emoji de base d'une valeur (éventuellement avec teint).
    public func emoji(matching value: String) -> Emoji? {
        emojis.first { $0.value == value || $0.skinTones.contains(value) }
    }

    // MARK: Recherche

    /// Recherche par mots-clés : chaque mot tapé doit commencer un mot-clé.
    /// Langue courante d'abord, puis les autres. « coeur » trouve « cœur ».
    public func search(_ query: String, language: Language, limit: Int = 40) -> [Emoji] {
        let normalized = Self.normalize(query).trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { return [] }
        let tokens = normalized.split(separator: " ").map(String.init)
        var results: [Emoji] = []
        var seen = Set<Int>()
        for searched in [language] + Language.allCases.filter({ $0 != language }) {
            for emoji in ranked(tokens: tokens, phrase: normalized, language: searched) where seen.insert(emoji.id).inserted {
                results.append(emoji)
                if results.count == limit { return results }
            }
        }
        return results
    }

    /// Classement : nom exact, puis mot-clé exact, puis préfixe ; à égalité, les emojis
    /// les plus utilisés d'abord, puis le nom le plus court (« cœur rouge » avant
    /// « visage souriant avec yeux en forme de cœur »).
    private func ranked(tokens: [String], phrase: String, language: Language) -> [Emoji] {
        let index = words(for: language)
        var matches: [(tier: Int, popularity: Int, nameLength: Int, emoji: Emoji)] = []
        for emoji in emojis {
            let words = index[emoji.id]
            guard tokens.allSatisfy({ token in words.contains { $0.hasPrefix(token) } }) else { continue }
            let phrases = (keywords[language]?[emoji.id] ?? "").split(separator: "|")
                .map { Self.normalize(String($0)).trimmingCharacters(in: .whitespaces) }
            let name = phrases.first ?? ""
            let tier = name == phrase ? 0 : phrases.contains(phrase) ? 1 : words.contains(tokens.last ?? "") ? 2 : 3
            let popularity = Self.popularity[emoji.value.unicodeScalars.filter { $0 != "\u{FE0F}" }.map(String.init).joined()]
                ?? Int.max
            matches.append((tier, popularity, name.count, emoji))
        }
        return matches.sorted {
            ($0.tier, $0.popularity, $0.nameLength, $0.emoji.id) < ($1.tier, $1.popularity, $1.nameLength, $1.emoji.id)
        }.map(\.emoji)
    }

    /// Emojis les plus utilisés (d'après les statistiques de fréquence publiées par Unicode),
    /// du plus fréquent au moins fréquent. Clés sans sélecteur de variante (U+FE0F).
    private static let popularity: [String: Int] = {
        let ordered = """
        😂 ❤ 🤣 👍 😭 🙏 😘 🥰 😍 😊 🎉 😁 💕 🥺 😅 🔥 ☺ 🤦 ♥ 🤷 🙄 😆 🤗 😉 🎂 🤔 👏 🙂 😳 🥳 😎 👌 💜 😔 💪 ✨ 💖 👀 \
        😋 😏 😢 👉 💗 😩 💯 🌹 💞 🎈 💙 😃 😡 💐 😜 🙈 🤞 😄 🤤 🙌 🤪 ❣ 😀 💋 💀 👇 💔 😌 💓 🤩 🙃 😬 😱 😴 🤭 😐 \
        🌞 😒 😇 🌸 😈 🎶 ✌ 🎊 🥵 😞 💚 ☀ 🖤 💰 😚 👑 🎁 💥 🙋 ☹ 😑 🥴 👈 💩 ✅ 🐱 🐶 🌈 ⭐ 🍕 ☕ 🍾 🥂 🚀
        """
        let list = ordered.split(whereSeparator: \.isWhitespace).map(String.init)
        return Dictionary(list.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }()

    /// Mots-clés découpés en mots, normalisés une seule fois par langue.
    private func words(for language: Language) -> [[String]] {
        if let cached = searchIndex[language] { return cached }
        let built = (keywords[language] ?? []).map { line in
            Self.normalize(line).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        searchIndex[language] = built
        return built
    }

    static func normalize(_ text: String) -> String {
        TextFolding.fold(text)
            .replacingOccurrences(of: "œ", with: "oe")
            .replacingOccurrences(of: "æ", with: "ae")
    }
}

/// Emojis récents et teints choisis. Persistés dans l'App Group avec l'Accès complet,
/// en mémoire seulement sinon.
public final class EmojiPreferences {
    public static let maxRecents = 32
    private let defaults: UserDefaults?
    public private(set) var recents: [String]
    private var tones: [String: String]

    public enum Key {
        public static let recents = "emoji.recents"
        public static let tones = "emoji.tones"
    }

    /// Oublie les récents et les teints choisis.
    public static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: Key.recents)
        defaults.removeObject(forKey: Key.tones)
    }

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        recents = defaults?.stringArray(forKey: Key.recents) ?? []
        tones = defaults?.dictionary(forKey: Key.tones) as? [String: String] ?? [:]
    }

    public func record(_ emoji: String) {
        recents.removeAll { $0 == emoji }
        recents.insert(emoji, at: 0)
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        defaults?.set(recents, forKey: Key.recents)
    }

    /// Variante à afficher : le dernier teint choisi pour cet emoji, sinon la forme de base.
    public func displayedValue(for emoji: Emoji) -> String {
        tones[emoji.value] ?? emoji.value
    }

    public func setVariant(_ variant: String, for emoji: Emoji) {
        tones[emoji.value] = variant == emoji.value ? nil : variant
        defaults?.set(tones, forKey: Key.tones)
    }
}
