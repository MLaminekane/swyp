import Foundation

/// Un mot du modèle de langue.
public struct WordEntry: Equatable, Sendable {
    public let id: Int
    /// Graphie d'affichage (« Paris », « je », « I »).
    public let word: String
    public let lower: String
    public let count: Int
}

/// Modèle n-gramme en lecture seule (SQLite généré par Tools/build_language_models.py).
/// Le fichier est lu en mmap : seules les pages consultées sont chargées, et elles
/// restent « propres » (récupérables par le système), ce qui ménage les ~50 Mo de l'extension.
public final class NGramModel {
    public let language: Language
    public let totalCount: Int
    private let db: SQLiteDatabase
    private var entryCache: [String: WordEntry?] = [:]

    /// Schéma du fichier (le script Python crée le même).
    public static let schema = """
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE words(id INTEGER PRIMARY KEY, word TEXT NOT NULL, lower TEXT NOT NULL,
                           folded TEXT NOT NULL, count INTEGER NOT NULL);
        CREATE TABLE bigrams(w1 INTEGER NOT NULL, w2 INTEGER NOT NULL, count INTEGER NOT NULL,
                             PRIMARY KEY(w1, w2)) WITHOUT ROWID;
        CREATE TABLE trigrams(w1 INTEGER NOT NULL, w2 INTEGER NOT NULL, w3 INTEGER NOT NULL,
                              count INTEGER NOT NULL, PRIMARY KEY(w1, w2, w3)) WITHOUT ROWID;
        CREATE INDEX words_folded ON words(folded, count DESC);
        CREATE INDEX words_lower ON words(lower);
        """

    public init(path: String, language: Language) throws {
        db = try SQLiteDatabase(path: path, mode: .readOnly)
        try? db.execute("PRAGMA mmap_size = 67108864; PRAGMA cache_size = -1024;")
        totalCount = max(1, db.rows("SELECT value FROM meta WHERE key = 'total'") { Int($0.text(0)) ?? 1 }.first ?? 1)
        self.language = language
    }

    /// Modèle embarqué dans SharedKit.framework (chargé à la première utilisation).
    public static func bundled(_ language: Language) -> NGramModel? {
        guard let url = Bundle(for: BundleToken.self)
            .url(forResource: language.rawValue, withExtension: "sqlite", subdirectory: "LanguageModels") else { return nil }
        return try? NGramModel(path: url.path, language: language)
    }

    // MARK: Requêtes

    private static let columns = "w.id, w.word, w.lower, w.count"
    /// Borne haute d'une recherche par préfixe (plus grand caractère Unicode).
    private static let prefixEnd = "\u{10FFFF}"

    private static func entry(_ row: SQLiteRow) -> WordEntry {
        WordEntry(id: row.int(0), word: row.text(1), lower: row.text(2), count: row.int(3))
    }

    private static func pair(_ row: SQLiteRow) -> (entry: WordEntry, count: Int) {
        (entry(row), row.int(4))
    }

    public func entry(for lower: String) -> WordEntry? {
        if let cached = entryCache[lower] { return cached }
        let found = db.rows(
            "SELECT \(Self.columns) FROM words w WHERE w.lower = ?1 ORDER BY w.count DESC LIMIT 1",
            [.text(lower)], map: Self.entry
        ).first
        if entryCache.count > 4096 { entryCache.removeAll(keepingCapacity: true) }
        entryCache[lower] = .some(found)
        return found
    }

    /// Mots commençant par `foldedPrefix` (sans accents), les plus fréquents d'abord.
    public func completions(foldedPrefix: String, limit: Int) -> [WordEntry] {
        db.rows(
            "SELECT \(Self.columns) FROM words w WHERE w.folded >= ?1 AND w.folded < ?2 AND w.id > 0 ORDER BY w.count DESC LIMIT ?3",
            [.text(foldedPrefix), .text(foldedPrefix + Self.prefixEnd), .int(limit)], map: Self.entry
        )
    }

    /// Mots de même forme sans accents (« etait » → « était »).
    public func variants(folded: String) -> [WordEntry] {
        db.rows(
            "SELECT \(Self.columns) FROM words w WHERE w.folded = ?1 AND w.id > 0 ORDER BY w.count DESC LIMIT 5",
            [.text(folded)], map: Self.entry
        )
    }

    /// Mots qui suivent `w1`, filtrés par préfixe (vide = tous).
    public func successors(of w1: Int, foldedPrefix: String = "", limit: Int) -> [(entry: WordEntry, count: Int)] {
        db.rows(
            """
            SELECT \(Self.columns), b.count FROM bigrams b JOIN words w ON w.id = b.w2
            WHERE b.w1 = ?1 AND w.folded >= ?2 AND w.folded < ?3 ORDER BY b.count DESC LIMIT ?4
            """,
            [.int(w1), .text(foldedPrefix), .text(foldedPrefix + Self.prefixEnd), .int(limit)], map: Self.pair
        )
    }

    /// Mots qui suivent `w1 w2`, filtrés par préfixe (vide = tous).
    public func successors(of w1: Int, _ w2: Int, foldedPrefix: String = "", limit: Int) -> [(entry: WordEntry, count: Int)] {
        db.rows(
            """
            SELECT \(Self.columns), t.count FROM trigrams t JOIN words w ON w.id = t.w3
            WHERE t.w1 = ?1 AND t.w2 = ?2 AND w.folded >= ?3 AND w.folded < ?4 ORDER BY t.count DESC LIMIT ?5
            """,
            [.int(w1), .int(w2), .text(foldedPrefix), .text(foldedPrefix + Self.prefixEnd), .int(limit)], map: Self.pair
        )
    }

    /// Les identifiants du corpus sont attribués par fréquence décroissante.
    /// L’index words_folded filtre les extrémités avant de matérialiser les chaînes.
    func swipeWords(initial: String, endings: String, rankLimit: Int) -> [SwipeWord] {
        db.rows("""
            SELECT w.word, w.count FROM words w INDEXED BY words_folded
            WHERE w.folded >= ?1 AND w.folded < ?2 AND w.id BETWEEN 1 AND ?3
              AND instr(?4, substr(rtrim(w.folded, '''’-'), -1, 1)) > 0
            """, [.text(initial), .text(initial + Self.prefixEnd), .int(rankLimit), .text(endings)]) {
                SwipeWord(text: $0.text(0), frequency: Double($0.int(1)) / Double(totalCount))
            }
    }

    /// Élisions courantes en un seul mot (« j'ai », « c'est », « l'homme ») : on les swipe d'un trait.
    public func elisionPairs(limit: Int) -> [(text: String, count: Int)] {
        guard language == .french else { return [] }
        var pairs: [(text: String, count: Int)] = []
        for elision in Tokenizer.frenchElisions {
            guard let head = entry(for: elision + "'") else { continue }
            for (next, count) in successors(of: head.id, limit: limit) {
                pairs.append((head.lower + next.word, count))
            }
        }
        return pairs
    }

    public func bigramCount(_ w1: Int, _ w2: Int) -> Int {
        db.integer("SELECT count FROM bigrams WHERE w1 = ?1 AND w2 = ?2", [.int(w1), .int(w2)]) ?? 0
    }

    public func trigramCount(_ w1: Int, _ w2: Int, _ w3: Int) -> Int {
        db.integer("SELECT count FROM trigrams WHERE w1 = ?1 AND w2 = ?2 AND w3 = ?3", [.int(w1), .int(w2), .int(w3)]) ?? 0
    }
}

private final class BundleToken {}
