import Foundation

/// Sauvegarde et restauration des données de Swyp dans un fichier JSON :
/// réglages, emojis récents et teints, snippets, mots appris et leurs enchaînements.
/// Les clés API (Keychain) et l'historique du presse-papiers n'y sont pas.
public enum SwypBackup {
    public static let format = "swyp-backup"
    public static let version = 1
    /// Clés des UserDefaults partagés incluses dans la sauvegarde.
    static let preferencePrefixes = ["settings.", "emoji."]

    public enum BackupError: Error, Equatable, LocalizedError {
        case invalidFile
        case newerVersion(Int)

        public var errorDescription: String? {
            switch self {
            case .invalidFile: tr("Ce fichier n'est pas une sauvegarde Swyp.")
            case .newerVersion(let version): tr("Sauvegarde faite par une version plus récente de Swyp (format \(version)).")
            }
        }
    }

    /// Ce que la restauration a fait.
    public struct Report: Equatable, Sendable {
        public var preferences = 0
        public var snippets = 0
        /// Snippets ignorés : raccourci déjà pris par un autre snippet.
        public var skippedSnippets = 0
        public var words = 0
    }

    public static func fileName(at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return "Swyp-\(formatter.string(from: date)).json"
    }

    public static func export(defaults: UserDefaults, lexicon: PersonalLexicon?, snippets: SnippetStore?,
                              now: Date = Date(), wordLimit: Int? = nil,
                              excludedKeys: Set<String> = []) throws -> Data {
        var preferences: [String: Any] = [:]
        for (key, value) in defaults.dictionaryRepresentation()
        where preferencePrefixes.contains(where: key.hasPrefix) && !excludedKeys.contains(key)
            && JSONSerialization.isValidJSONObject([value]) {
            preferences[key] = value
        }
        let snippetList: [[String: Any]] = (snippets?.all() ?? []).map {
            ["id": $0.id, "title": $0.title, "shortcut": $0.shortcut, "content": $0.content, "uses": $0.uses]
        }
        var root: [String: Any] = [
            "format": format,
            "version": version,
            "created": ISO8601DateFormatter().string(from: now),
            "preferences": preferences,
            "snippets": snippetList,
        ]
        if let lexicon {
            var snapshot = lexicon.snapshot()
            // Ordre stable, plus fréquents d'abord : deux exports du même contenu sont identiques.
            snapshot.words.sort { $0.count != $1.count ? $0.count > $1.count : $0.word < $1.word }
            snapshot.bigrams.sort {
                $0.count != $1.count ? $0.count > $1.count : ($0.prev, $0.next) < ($1.prev, $1.next)
            }
            if let wordLimit {
                snapshot.words = Array(snapshot.words.prefix(wordLimit))
                snapshot.bigrams = Array(snapshot.bigrams.prefix(wordLimit))
            }
            let data = try JSONEncoder().encode(snapshot)
            root["lexicon"] = try JSONSerialization.jsonObject(with: data)
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Restaure en fusionnant : rien n'est effacé, les éléments de la sauvegarde s'ajoutent
    /// (un snippet de même identifiant est remplacé, un mot garde le plus grand compteur).
    public static func restore(_ data: Data, defaults: UserDefaults, lexicon: PersonalLexicon?,
                               snippets: SnippetStore?) throws -> Report {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["format"] as? String == format else { throw BackupError.invalidFile }
        let fileVersion = root["version"] as? Int ?? 0
        guard fileVersion <= version else { throw BackupError.newerVersion(fileVersion) }

        var report = Report()
        for (key, value) in root["preferences"] as? [String: Any] ?? [:]
        where preferencePrefixes.contains(where: key.hasPrefix) {
            if key == SettingsStore.savedActionsKey {
                guard let rows = value as? [[String: String]] else { continue }
                let existing = defaults.array(forKey: key) as? [[String: String]] ?? []
                var ids = Set<UUID>()
                let merged = (rows + existing).filter { row in
                    guard let id = UUID(uuidString: row["id"] ?? ""),
                          SavedAIAction(id: id, title: row["title"] ?? "", instruction: row["instruction"] ?? "") != nil
                    else { return false }
                    return ids.insert(id).inserted
                }
                defaults.set(merged, forKey: key)
            } else {
                defaults.set(value, forKey: key)
            }
            report.preferences += 1
        }

        if let snippets {
            for item in root["snippets"] as? [[String: Any]] ?? [] {
                guard let content = item["content"] as? String, !content.isEmpty else { continue }
                let snippet = Snippet(id: item["id"] as? String ?? UUID().uuidString,
                                      title: item["title"] as? String ?? "",
                                      shortcut: item["shortcut"] as? String ?? "",
                                      content: content,
                                      uses: item["uses"] as? Int ?? 0)
                do {
                    try snippets.save(snippet)
                    report.snippets += 1
                } catch {
                    report.skippedSnippets += 1
                }
            }
        }

        if let lexicon, let object = root["lexicon"],
           let data = try? JSONSerialization.data(withJSONObject: object),
           let snapshot = try? JSONDecoder().decode(PersonalLexicon.Snapshot.self, from: data) {
            lexicon.merge(snapshot)
            report.words = snapshot.words.count
        }
        return report
    }
}
