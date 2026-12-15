import Foundation

/// Un mot appris.
public struct PersonalEntry: Equatable, Sendable {
    public let word: String
    public let lower: String
    public let count: Int
    /// Choisi explicitement (suggestion touchée, autocorrection annulée).
    public let accepted: Bool

    let updated: TimeInterval

    /// Un choix explicite et récent pèse davantage, sans effacer les habitudes anciennes.
    func preference(at now: TimeInterval) -> Double {
        let days = max(0, now - updated) / 86400
        let recent = 0.65 + 0.35 / (1 + days / 14)
        return recent * (accepted ? 1.25 : 1)
    }

    /// Deux utilisations ou une validation explicite suffisent.
    public var isKnown: Bool { accepted || count >= PersonalLexicon.knownThreshold }
}

/// Apprentissage personnel : mots et enchaînements tapés par l'utilisateur.
/// Stocké uniquement sur l'appareil, dans l'App Group (avec l'Accès complet),
/// ou en mémoire pour la session sinon. Effaçable depuis l'app.
public final class PersonalLexicon {
    public static let fileName = "personal-lexicon.sqlite"
    public static let knownThreshold = 2

    public static var sharedURL: URL? {
        AppGroup.containerURL?.appendingPathComponent(fileName)
    }

    private let db: SQLiteDatabase
    public let isPersistent: Bool

    /// `url` nil : base en mémoire (rien n'est écrit sur le disque).
    public init(url: URL?) throws {
        if let url {
            db = try SQLiteDatabase(path: url.path, mode: .readWrite)
        } else {
            db = try .inMemory()
        }
        isPersistent = url != nil
        // synchronous=OFF : pas de fsync à chaque mot. Perdre le dernier mot appris
        // en cas de plantage est sans gravité ; la frappe, elle, reste fluide.
        try db.execute("""
            PRAGMA synchronous = OFF;
            CREATE TABLE IF NOT EXISTS words(
                lower TEXT PRIMARY KEY, word TEXT NOT NULL, folded TEXT NOT NULL,
                count INTEGER NOT NULL, accepted INTEGER NOT NULL DEFAULT 0, updated REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS words_folded ON words(folded);
            CREATE TABLE IF NOT EXISTS bigrams(
                prev TEXT NOT NULL, next TEXT NOT NULL, count INTEGER NOT NULL,
                PRIMARY KEY(prev, next)) WITHOUT ROWID;
            """)
    }

    /// Mots qu'on accepte d'apprendre : lettres (et ' -), sans chiffres ni espaces.
    public static func isLearnable(_ word: String) -> Bool {
        (2...40).contains(word.count) && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "-" }
    }

    /// Enregistre un mot validé. `display` : graphie à mémoriser (nil en début de phrase,
    /// où la majuscule ne dit rien du mot).
    public func record(_ word: String, previous: String?, accepted: Bool, display: String?) {
        guard Self.isLearnable(word) else { return }
        let lower = word.lowercased()
        try? db.run(
            """
            INSERT INTO words(lower, word, folded, count, accepted, updated) VALUES (?1, ?2, ?3, 1, ?4, ?5)
            ON CONFLICT(lower) DO UPDATE SET count = count + 1, accepted = max(accepted, excluded.accepted),
                word = coalesce(?6, word), updated = excluded.updated
            """,
            [.text(lower), .text(display ?? lower), .text(TextFolding.fold(word)), .int(accepted ? 1 : 0),
             .double(Date().timeIntervalSince1970), display.map(SQLiteValue.text) ?? .null]
        )
        if let previous, previous == Tokenizer.sentenceStart || Self.isLearnable(previous) {
            try? db.run(
                """
                INSERT INTO bigrams(prev, next, count) VALUES (?1, ?2, 1)
                ON CONFLICT(prev, next) DO UPDATE SET count = count + 1
                """,
                [.text(previous.lowercased()), .text(lower)]
            )
        }
    }

    private static let columns = "w.word, w.lower, w.count, w.accepted, w.updated"
    private static let known = "(w.accepted = 1 OR w.count >= \(knownThreshold))"
    private static let prefixEnd = "\u{10FFFF}"

    private static func entry(_ row: SQLiteRow) -> PersonalEntry {
        PersonalEntry(word: row.text(0), lower: row.text(1), count: row.int(2), accepted: row.int(3) == 1, updated: row.double(4))
    }

    public func entry(for lower: String) -> PersonalEntry? {
        db.rows("SELECT \(Self.columns) FROM words w WHERE w.lower = ?1", [.text(lower)], map: Self.entry).first
    }

    public func completions(foldedPrefix: String, limit: Int) -> [PersonalEntry] {
        db.rows(
            """
            SELECT \(Self.columns) FROM words w
            WHERE w.folded >= ?1 AND w.folded < ?2 AND \(Self.known) ORDER BY w.count DESC, w.accepted DESC, w.updated DESC LIMIT ?3
            """,
            [.text(foldedPrefix), .text(foldedPrefix + Self.prefixEnd), .int(limit)], map: Self.entry
        )
    }

    public func successors(of previous: String, foldedPrefix: String = "", limit: Int) -> [(entry: PersonalEntry, count: Int)] {
        db.rows(
            """
            SELECT \(Self.columns), b.count FROM bigrams b JOIN words w ON w.lower = b.next
            WHERE b.prev = ?1 AND w.folded >= ?2 AND w.folded < ?3 AND \(Self.known)
            ORDER BY b.count DESC, w.accepted DESC, w.updated DESC LIMIT ?4
            """,
            [.text(previous), .text(foldedPrefix), .text(foldedPrefix + Self.prefixEnd), .int(limit)]
        ) { (Self.entry($0), $0.int(5)) }
    }

    /// Mots appris les plus utilisés (ajoutés au vocabulaire du swipe).
    public func topKnownWords(limit: Int) -> [PersonalEntry] {
        db.rows("SELECT \(Self.columns) FROM words w WHERE \(Self.known) ORDER BY w.count DESC LIMIT ?1",
                [.int(limit)], map: Self.entry)
    }

    /// Nombre de mots appris (affiché dans l'app).
    public func wordCount() -> Int {
        db.integer("SELECT COUNT(*) FROM words") ?? 0
    }

    // MARK: Gestion des données (app)

    /// Mots appris, les plus utilisés d'abord ; `query` filtre sans accents ni casse.
    public func entries(matching query: String = "", limit: Int = 1000) -> [PersonalEntry] {
        let folded = TextFolding.fold(query.trimmingCharacters(in: .whitespaces))
        if folded.isEmpty {
            return db.rows("SELECT \(Self.columns) FROM words w ORDER BY w.count DESC, w.lower LIMIT ?1",
                           [.int(limit)], map: Self.entry)
        }
        return db.rows("SELECT \(Self.columns) FROM words w WHERE instr(w.folded, ?1) > 0 ORDER BY w.count DESC, w.lower LIMIT ?2",
                       [.text(folded), .int(limit)], map: Self.entry)
    }

    /// Oublie un mot et ses enchaînements.
    public func delete(lower: String) {
        try? db.run("DELETE FROM words WHERE lower = ?1", [.text(lower)])
        try? db.run("DELETE FROM bigrams WHERE prev = ?1 OR next = ?1", [.text(lower)])
    }

    /// Ajoute un mot à la main : proposé tout de suite (comme un mot choisi dans la barre).
    @discardableResult
    public func addWord(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isLearnable(trimmed) else { return false }
        record(trimmed, previous: nil, accepted: true, display: trimmed)
        return true
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        public struct Word: Codable, Equatable, Sendable {
            public var word: String
            public var count: Int
            public var accepted: Bool
        }
        public struct Bigram: Codable, Equatable, Sendable {
            public var prev: String
            public var next: String
            public var count: Int
        }
        public var words: [Word]
        public var bigrams: [Bigram]
    }

    public func snapshot() -> Snapshot {
        let words = db.rows("SELECT word, count, accepted FROM words ORDER BY count DESC") {
            Snapshot.Word(word: $0.text(0), count: $0.int(1), accepted: $0.int(2) == 1)
        }
        let bigrams = db.rows("SELECT prev, next, count FROM bigrams") {
            Snapshot.Bigram(prev: $0.text(0), next: $0.text(1), count: $0.int(2))
        }
        return Snapshot(words: words, bigrams: bigrams)
    }

    /// Fusionne une sauvegarde : un mot déjà connu garde le plus grand des deux compteurs.
    public func merge(_ snapshot: Snapshot) {
        let now = Date().timeIntervalSince1970
        try? db.execute("BEGIN")
        for word in snapshot.words where Self.isLearnable(word.word) {
            try? db.run(
                """
                INSERT INTO words(lower, word, folded, count, accepted, updated) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                ON CONFLICT(lower) DO UPDATE SET count = max(count, excluded.count),
                    accepted = max(accepted, excluded.accepted)
                """,
                [.text(word.word.lowercased()), .text(word.word), .text(TextFolding.fold(word.word)),
                 .int(max(word.count, 1)), .int(word.accepted ? 1 : 0), .double(now)]
            )
        }
        for bigram in snapshot.bigrams {
            try? db.run(
                """
                INSERT INTO bigrams(prev, next, count) VALUES (?1, ?2, ?3)
                ON CONFLICT(prev, next) DO UPDATE SET count = max(count, excluded.count)
                """,
                [.text(bigram.prev.lowercased()), .text(bigram.next.lowercased()), .int(max(bigram.count, 1))]
            )
        }
        try? db.execute("COMMIT")
    }

    public func eraseAll() {
        try? db.execute("DELETE FROM words; DELETE FROM bigrams; VACUUM;")
    }
}
