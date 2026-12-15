import Foundation
import SQLite3

/// Valeur liée à une requête SQLite.
public enum SQLiteValue {
    case int(Int)
    case double(Double)
    case text(String)
    case blob(Data)
    case null
}

public struct SQLiteError: Error, CustomStringConvertible {
    public let description: String
}

/// Petite enveloppe autour de l'API C de SQLite (aucune dépendance externe).
/// Les requêtes préparées sont mises en cache : une requête répétée à chaque
/// frappe n'est compilée qu'une fois.
/// Pas thread-safe : chaque instance est utilisée depuis un seul acteur (ici le main actor).
public final class SQLiteDatabase {
    public enum Mode {
        /// Fichier en lecture seule du bundle : `immutable=1` évite tout verrou et journal.
        case readOnly
        case readWrite
    }

    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    public init(path: String, mode: Mode) throws {
        var db: OpaquePointer?
        let code: Int32
        switch mode {
        case .readOnly:
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            code = sqlite3_open_v2("file:\(encoded)?immutable=1", &db,
                                   SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        case .readWrite:
            code = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil)
        }
        guard code == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(code)"
            sqlite3_close(db)
            throw SQLiteError(description: "Ouverture impossible de \(path) : \(message)")
        }
        handle = db
    }

    public static func inMemory() throws -> SQLiteDatabase {
        try SQLiteDatabase(path: ":memory:", mode: .readWrite)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }

    /// Exécute un ou plusieurs ordres SQL sans paramètre.
    public func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    /// Exécute un ordre d'écriture.
    public func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { reset(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw lastError() }
    }

    /// Lit toutes les lignes d'une requête. Une erreur de lecture renvoie un tableau vide :
    /// le clavier doit continuer à fonctionner, même sans suggestions.
    public func rows<T>(_ sql: String, _ values: [SQLiteValue] = [], map: (SQLiteRow) -> T) -> [T] {
        guard let statement = try? prepare(sql, values) else { return [] }
        defer { reset(statement) }
        var result: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(map(SQLiteRow(statement: statement)))
        }
        return result
    }

    /// Premier entier d'une requête (COUNT, SUM…).
    public func integer(_ sql: String, _ values: [SQLiteValue] = []) -> Int? {
        rows(sql, values) { $0.int(0) }.first
    }

    private func prepare(_ sql: String, _ values: [SQLiteValue]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statements[sql] {
            statement = cached
        } else {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
                throw lastError()
            }
            statements[sql] = prepared
            statement = prepared
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .int(let number): sqlite3_bind_int64(statement, index, Int64(number))
            case .double(let number): sqlite3_bind_double(statement, index, number)
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .blob(let data):
                _ = data.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), Self.transient)
                }
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func reset(_ statement: OpaquePointer) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
    }

    private func lastError() -> SQLiteError {
        SQLiteError(description: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "base fermée")
    }

    /// SQLITE_TRANSIENT : SQLite copie la chaîne liée.
    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }
}

/// Ligne courante d'une requête.
public struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    public func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    public func double(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    public func blob(_ column: Int32) -> Data {
        guard let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, column)))
    }

    public func text(_ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: pointer)
    }
}
