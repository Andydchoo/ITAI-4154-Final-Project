import Foundation
import SQLite3

/// A thin wrapper over the system `libsqlite3` (no third-party dependency).
///
/// A connection is not thread-safe and not `Sendable`: each one is owned by exactly one actor,
/// which serializes access. The library store uses one writer and one reader connection on
/// a WAL database, so reads never wait for a sync transaction.
public final class SQLiteConnection {
    private var handle: OpaquePointer?
    private var statements: [String: SQLiteStatement] = [:]

    /// Opens (creating it if needed) the database at `url`, or a private in-memory database
    /// when `url` is nil.
    public init(url: URL?) throws {
        let path = url?.path(percentEncoded: false) ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let status = sqlite3_open_v2(path, &handle, flags, nil)
        guard status == SQLITE_OK, handle != nil else {
            let error = SQLiteError(status, handle)
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
        sqlite3_busy_timeout(handle, 5_000)
        sqlite3_extended_result_codes(handle, 1)
    }

    deinit {
        statements.removeAll()
        sqlite3_close_v2(handle)
    }

    /// Runs one or more statements without results (schema, pragmas).
    public func execute(_ sql: String) throws {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw SQLiteError(status, handle) }
    }

    /// A cached prepared statement, reset and with its bindings cleared.
    public func prepare(_ sql: String) throws -> SQLiteStatement {
        if let cached = statements[sql] {
            cached.reset()
            return cached
        }
        var pointer: OpaquePointer?
        let status = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &pointer, nil)
        guard status == SQLITE_OK, let pointer else { throw SQLiteError(status, handle) }
        let statement = SQLiteStatement(pointer, connection: handle)
        statements[sql] = statement
        return statement
    }

    /// Runs `body` in one transaction; rolls back if it throws.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Runs a query and maps every row.
    public func query<T>(_ sql: String, _ bindings: [SQLiteValue] = [], row: (SQLiteStatement) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        try statement.bind(bindings)
        var results: [T] = []
        while try statement.step() {
            results.append(try row(statement))
        }
        return results
    }

    /// Runs a statement that returns no rows.
    public func run(_ sql: String, _ bindings: [SQLiteValue] = []) throws {
        let statement = try prepare(sql)
        try statement.bind(bindings)
        while try statement.step() {}
    }

    /// The first column of the first row, as an integer.
    public func scalar(_ sql: String, _ bindings: [SQLiteValue] = []) throws -> Int {
        try query(sql, bindings) { $0.int(0) }.first ?? 0
    }

    public var userVersion: Int {
        get throws { try scalar("PRAGMA user_version") }
    }

    public func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }

    /// Rows changed by the most recent INSERT/UPDATE/DELETE.
    public var changes: Int { Int(sqlite3_changes(handle)) }

    /// The rowid of the most recent INSERT on this connection.
    public var lastInsertRowID: Int { Int(sqlite3_last_insert_rowid(handle)) }
}

/// A prepared statement owned by its connection.
public final class SQLiteStatement {
    private let pointer: OpaquePointer
    private let connection: OpaquePointer?

    fileprivate init(_ pointer: OpaquePointer, connection: OpaquePointer?) {
        self.pointer = pointer
        self.connection = connection
    }

    deinit {
        sqlite3_finalize(pointer)
    }

    fileprivate func reset() {
        sqlite3_reset(pointer)
        sqlite3_clear_bindings(pointer)
    }

    public func bind(_ values: [SQLiteValue]) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .null:
                status = sqlite3_bind_null(pointer, index)
            case .int(let int):
                status = sqlite3_bind_int64(pointer, index, Int64(int))
            case .double(let double):
                status = sqlite3_bind_double(pointer, index, double)
            case .text(let text):
                status = sqlite3_bind_text(pointer, index, text, -1, SQLiteStatement.transient)
            }
            guard status == SQLITE_OK else { throw SQLiteError(status, connection) }
        }
    }

    /// Advances to the next row. Returns false when done.
    public func step() throws -> Bool {
        switch sqlite3_step(pointer) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        case let status: throw SQLiteError(status, connection)
        }
    }

    public func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(pointer, column))
    }

    public func optionalInt(_ column: Int32) -> Int? {
        sqlite3_column_type(pointer, column) == SQLITE_NULL ? nil : int(column)
    }

    public func double(_ column: Int32) -> Double {
        sqlite3_column_double(pointer, column)
    }

    public func optionalDouble(_ column: Int32) -> Double? {
        sqlite3_column_type(pointer, column) == SQLITE_NULL ? nil : double(column)
    }

    public func text(_ column: Int32) -> String {
        optionalText(column) ?? ""
    }

    public func optionalText(_ column: Int32) -> String? {
        guard let text = sqlite3_column_text(pointer, column) else { return nil }
        return String(cString: text)
    }

    /// `SQLITE_TRANSIENT`: SQLite copies the bound text before the call returns.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

public enum SQLiteValue: Sendable, Equatable {
    case null
    case int(Int)
    case double(Double)
    case text(String)

    public static func optional(_ value: String?) -> SQLiteValue { value.map(SQLiteValue.text) ?? .null }
    public static func optional(_ value: Int?) -> SQLiteValue { value.map(SQLiteValue.int) ?? .null }
    public static func optional(_ value: Double?) -> SQLiteValue { value.map(SQLiteValue.double) ?? .null }
}

struct SQLiteError: Error, CustomStringConvertible, Sendable {
    let code: Int32
    let message: String

    init(_ code: Int32, _ handle: OpaquePointer?) {
        self.code = code
        self.message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) }
            ?? String(cString: sqlite3_errstr(code))
    }

    var description: String { "SQLite error \(code): \(message)" }

    /// The file is not a usable database: `SQLITE_CORRUPT` or `SQLITE_NOTADB`, in any
    /// extended form (the primary code is the low byte).
    var isCorruptDatabase: Bool {
        let primary = code & 0xff
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }
}
