import Foundation
import SQLite3

// OpenCode keeps everything in one SQLite file. Opened to read only, so nothing
// here can change it.
final class Database {
    private var db: OpaquePointer?

    init?(path: String) {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 50)
    }
    deinit { sqlite3_close(db) }

    // One row of an answer, read by column.
    struct Row {
        fileprivate let statement: OpaquePointer?
        func text(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        func number(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func has(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) != SQLITE_NULL }
        func seconds(_ i: Int32) -> Double { saneSeconds(number(i) / 1000) } // they are kept in ms
    }

    // nil when it could not be read now. A question this version of the file has no
    // table for has no rows.
    func rows<T>(_ sql: String, _ values: [Any] = [], _ read: (Row) -> T) -> [T]? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        switch sqlite3_prepare_v2(db, sql, -1, &statement, nil) {
        case SQLITE_OK: break
        case SQLITE_ERROR: return []
        default: return nil
        }
        for (i, value) in values.enumerated() {
            if let number = value as? Double {
                sqlite3_bind_double(statement, Int32(i + 1), number)
            } else {
                // SQLITE_TRANSIENT, which Swift does not import: SQLite copies the text.
                sqlite3_bind_text(statement, Int32(i + 1), "\(value)", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
        }
        var found: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: found.append(read(Row(statement: statement)))
            case SQLITE_DONE: return found
            default: return nil
            }
        }
    }

    // Goes up when another program has written.
    var version: Double? { rows("PRAGMA data_version") { $0.number(0) }?.first }
}
