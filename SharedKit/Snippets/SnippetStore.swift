import Foundation

public enum SnippetStoreError: Error, Equatable {
    case duplicateShortcut
}

/// Bibliothèque de snippets dans l'App Group (snippets.sqlite).
/// L'app l'écrit ; le clavier la lit (Accès complet requis) et compte les utilisations.
public final class SnippetStore {
    public static let fileName = "snippets.sqlite"

    public static var sharedURL: URL? {
        AppGroup.containerURL?.appendingPathComponent(fileName)
    }

    private let db: SQLiteDatabase

    /// `url` nil : en mémoire (tests).
    public init(url: URL?) throws {
        db = try url.map { try SQLiteDatabase(path: $0.path, mode: .readWrite) } ?? .inMemory()
        try db.execute("""
            PRAGMA busy_timeout = 2000;
            CREATE TABLE IF NOT EXISTS snippets(
                id TEXT PRIMARY KEY, title TEXT NOT NULL, shortcut TEXT NOT NULL DEFAULT '',
                content TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
                uses INTEGER NOT NULL DEFAULT 0);
            CREATE UNIQUE INDEX IF NOT EXISTS snippets_shortcut
                ON snippets(shortcut COLLATE NOCASE) WHERE shortcut <> '';
            """)
    }

    /// Les plus utilisés d'abord, puis par titre.
    public func all() -> [Snippet] {
        db.rows("SELECT id, title, shortcut, content, uses FROM snippets ORDER BY uses DESC, title COLLATE NOCASE") { row in
            Snippet(id: row.text(0), title: row.text(1), shortcut: row.text(2), content: row.text(3), uses: row.int(4))
        }
    }

    /// Crée ou met à jour. Lève `duplicateShortcut` si le raccourci appartient à un autre snippet.
    public func save(_ snippet: Snippet, at date: Date = Date()) throws {
        let shortcut = snippet.shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        if !shortcut.isEmpty,
           let owner = db.rows("SELECT id FROM snippets WHERE shortcut = ?1 COLLATE NOCASE", [.text(shortcut)], map: { $0.text(0) }).first,
           owner != snippet.id {
            throw SnippetStoreError.duplicateShortcut
        }
        try db.run("""
            INSERT INTO snippets(id, title, shortcut, content, created, updated, uses) VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?6)
            ON CONFLICT(id) DO UPDATE SET title = excluded.title, shortcut = excluded.shortcut,
                content = excluded.content, updated = excluded.updated
            """, [.text(snippet.id), .text(snippet.title), .text(shortcut), .text(snippet.content),
                  .double(date.timeIntervalSince1970), .int(snippet.uses)])
    }

    public func delete(id: String) {
        try? db.run("DELETE FROM snippets WHERE id = ?1", [.text(id)])
    }

    public func recordUse(id: String) {
        try? db.run("UPDATE snippets SET uses = uses + 1 WHERE id = ?1", [.text(id)])
    }

    public func count() -> Int {
        db.integer("SELECT COUNT(*) FROM snippets") ?? 0
    }

    /// Exemples proposés dans l'app quand la bibliothèque est vide.
    public static let examples: [Snippet] = [
        Snippet(title: tr("Date du jour"), shortcut: ";date", content: "{date}"),
        Snippet(title: tr("Signature"), shortcut: ";sig", content: tr("Bien à vous,\nPrénom Nom")),
        Snippet(title: tr("Rendez-vous"), shortcut: tr(";rdv"),
                content: tr("Bonjour,\n\nSeriez-vous disponible le {curseur} pour un rendez-vous ?\n\nMerci !")),
        Snippet(title: tr("Coller avec guillemets"), shortcut: tr(";cit"), content: tr("« {presse-papiers} »")),
    ]
}
