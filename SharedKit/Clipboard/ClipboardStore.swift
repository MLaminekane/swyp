import Foundation
import CryptoKit

public enum ClipKind: String, Sendable, CaseIterable {
    case text = "Textes", link = "Liens", image = "Images", code = "Code"   // enregistrés dans la base

    public var title: String {
        switch self {
        case .text: tr("Textes")
        case .link: tr("Liens")
        case .image: tr("Images")
        case .code: tr("Code")
        }
    }

    public static func classify(_ input: String) -> Self {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains(where: \.isWhitespace) {
            let candidate = text.lowercased().hasPrefix("www.") ? "https://" + text : text
            if let url = URL(string: candidate), ["http", "https"].contains(url.scheme?.lowercased()),
               let host = url.host, !host.isEmpty { return .link }
        }
        if text.hasPrefix("```") || CodeLanguage.detect(text) != .plain ||
            text.range(of: #"(?m)^\s*(?:print\(|console\.log\(|(?:let|var|const|val)\s+\w+\s*=)"#, options: .regularExpression) != nil {
            return .code
        }
        return .text
    }
}


/// Un élément de l'historique du presse-papiers.
public struct ClipboardItem: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let created: Date
    public let pinned: Bool
    public let folder: String
    public let kind: ClipKind
    public let thumbnail: Data

    public func matches(_ query: String) -> Bool {
        query.isEmpty || text.localizedStandardContains(query) || folder.localizedStandardContains(query)
    }

    public func pasteText(clean: Bool) -> String {
        guard clean, kind == .text else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: #"(?m)[ \t]+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Historique du presse-papiers, dans l'App Group.
/// 50 éléments non épinglés au plus ; les épinglés ne sont jamais supprimés automatiquement.
public final class ClipboardStore {
    public static let fileName = "clipboard.sqlite"
    public static let maxItems = 50
    public static let maxImageBytes = 4 * 1024 * 1024
    /// Au-delà, le texte est tronqué (un roman copié n'a rien à faire dans l'historique).
    public static let maxLength = 10_000

    public static var sharedURL: URL? {
        AppGroup.containerURL?.appendingPathComponent(fileName)
    }

    private let db: SQLiteDatabase

    /// `url` nil : en mémoire (tests).
    public init(url: URL?) throws {
        db = try url.map { try SQLiteDatabase(path: $0.path, mode: .readWrite) } ?? .inMemory()
        try db.execute("""
            PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS items(
                id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL UNIQUE,
                created REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0);
            """)
        let columns = db.rows("PRAGMA table_info(items)") { $0.text(1) }
        for (name, type) in [("folder", "TEXT NOT NULL DEFAULT ''"), ("image", "BLOB"), ("thumbnail", "BLOB"), ("kind", "TEXT")] where !columns.contains(name) {
            try db.execute("ALTER TABLE items ADD COLUMN \(name) \(type)")
        }
        // Classer une seule fois les textes déjà présents lors de la mise à jour.
        for (id, text) in db.rows("SELECT id, text FROM items WHERE kind IS NULL", map: { ($0.int(0), $0.text(1)) }) {
            try db.run("UPDATE items SET kind = ? WHERE id = ?", [.text(ClipKind.classify(text).rawValue), .int(id)])
        }
    }

    /// Ajoute un texte ; s'il existe déjà, il remonte en tête.
    public func add(_ text: String, at date: Date = Date(), classifiedAs kind: ClipKind? = nil) {
        let stored = String(text.prefix(Self.maxLength))
        guard !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try? db.run(
            "INSERT INTO items(text, created, kind) VALUES (?1, ?2, ?3) ON CONFLICT(text) DO UPDATE SET created = excluded.created",
            [.text(stored), .double(date.timeIntervalSince1970), .text((kind ?? ClipKind.classify(stored)).rawValue)]
        )
        trim()
    }

    public func addImage(_ data: Data, thumbnail: Data, at date: Date = Date()) {
        guard !data.isEmpty, data.count <= Self.maxImageBytes, !thumbnail.isEmpty, thumbnail.count <= 100_000 else { return }
        let key = "image:" + Data(SHA256.hash(data: data)).base64EncodedString()
        try? db.run("""
            INSERT INTO items(text, created, kind, image, thumbnail) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(text) DO UPDATE SET created = excluded.created
            """, [.text(key), .double(date.timeIntervalSince1970), .text(ClipKind.image.rawValue), .blob(data), .blob(thumbnail)])
        trim()
    }

    public func image(id: Int) -> Data? {
        db.rows("SELECT image FROM items WHERE id = ? AND image IS NOT NULL", [.int(id)]) { $0.blob(0) }.first
    }

    public func move(id: Int, to folder: String) {
        let name = String(folder.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        try? db.run("UPDATE items SET folder = ? WHERE id = ?", [.text(name), .int(id)])
    }

    private func trim() {
        try? db.run("""
            DELETE FROM items WHERE pinned = 0 AND id NOT IN
                (SELECT id FROM items WHERE pinned = 0 ORDER BY created DESC LIMIT ?1)
            """, [.int(Self.maxItems)])
    }

    /// Épinglés d'abord, puis du plus récent au plus ancien.
    public func items() -> [ClipboardItem] {
        db.rows("SELECT id, text, created, pinned, folder, kind, thumbnail FROM items ORDER BY pinned DESC, created DESC, id DESC") { row in
            let kind = ClipKind(rawValue: row.text(5)) ?? .text
            return ClipboardItem(id: row.int(0), text: kind == .image ? "Image" : row.text(1),
                          created: Date(timeIntervalSince1970: row.double(2)), pinned: row.int(3) == 1,
                          folder: row.text(4), kind: kind, thumbnail: row.blob(6))
        }
    }

    public func setPinned(_ pinned: Bool, id: Int) {
        try? db.run("UPDATE items SET pinned = ?1 WHERE id = ?2", [.int(pinned ? 1 : 0), .int(id)])
    }

    public func delete(id: Int) {
        try? db.run("DELETE FROM items WHERE id = ?1", [.int(id)])
    }

    /// Efface les éléments non épinglés.
    public func clearUnpinned() {
        try? db.run("DELETE FROM items WHERE pinned = 0")
    }

    public func clearAll() {
        try? db.execute("DELETE FROM items; VACUUM;")
    }

    /// Effacement automatique des éléments non épinglés plus vieux que `days` jours (0 = jamais).
    public func purge(olderThan days: Int, now: Date = Date()) {
        guard days > 0 else { return }
        let limit = now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
        try? db.run("DELETE FROM items WHERE pinned = 0 AND created < ?1", [.double(limit)])
    }

    public func count() -> Int {
        db.integer("SELECT COUNT(*) FROM items") ?? 0
    }
}

/// Décide si un contenu copié peut entrer dans l'historique.
public enum ClipboardFilter {
    /// Types posés par les gestionnaires de mots de passe (convention nspasteboard.org).
    public static let concealedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
    ]

    public static func shouldStore(_ text: String, pasteboardTypes: [String], excludeSensitive: Bool) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if pasteboardTypes.contains(where: concealedTypes.contains) { return false }
        return !(excludeSensitive && looksSensitive(text))
    }

    /// Heuristiques : code à usage unique, carte bancaire, IBAN, ou mot de passe probable.
    public static func looksSensitive(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)

        // Code à usage unique : 4 à 8 chiffres seuls.
        if trimmed.allSatisfy(\.isNumber), (4...8).contains(trimmed.count) { return true }

        // Carte bancaire : 13 à 19 chiffres (espaces ou tirets permis) et clé de Luhn valide.
        if trimmed.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }), (13...19).contains(digits.count),
           luhnIsValid(digits) { return true }

        // IBAN : 2 lettres, 2 chiffres, puis 10 à 30 caractères alphanumériques.
        let compact = trimmed.replacingOccurrences(of: " ", with: "").uppercased()
        if compact.range(of: #"^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$"#, options: .regularExpression) != nil { return true }

        // Mot de passe probable : un seul « mot » de 8 à 64 caractères mêlant au moins
        // 3 familles (minuscules, majuscules, chiffres, symboles), hors adresse web ou e-mail.
        guard !trimmed.contains(where: \.isWhitespace), (8...64).contains(trimmed.count),
              !trimmed.contains("://"), !trimmed.lowercased().hasPrefix("www."), !trimmed.contains("@") else { return false }
        let families = [
            trimmed.contains(where: \.isLowercase), trimmed.contains(where: \.isUppercase),
            trimmed.contains(where: \.isNumber), trimmed.contains { !$0.isLetter && !$0.isNumber },
        ].filter { $0 }.count
        return families >= 3
    }

    static func luhnIsValid(_ digits: String) -> Bool {
        var sum = 0
        for (offset, character) in digits.reversed().enumerated() {
            guard let value = character.wholeNumberValue else { return false }
            let doubled = offset % 2 == 1 ? value * 2 : value
            sum += doubled > 9 ? doubled - 9 : doubled
        }
        return sum % 10 == 0
    }
}
