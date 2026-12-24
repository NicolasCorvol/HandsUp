import Foundation
import SQLite3

/// Which process runs a conversation, from Codex's own log database. Only the name of the process
/// is read, never what was logged.
struct CodexLogs {
    var url: URL

    init(home: URL) { url = home.appendingPathComponent("logs_2.sqlite") }

    func holder(of conversation: String) -> Int32? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let text = "SELECT process_uuid FROM logs WHERE thread_id = ? AND process_uuid IS NOT NULL ORDER BY ts DESC, ts_nanos DESC LIMIT 1"
        guard sqlite3_prepare_v2(database, text, -1, &query, nil) == SQLITE_OK else { return nil }
        // SQLite makes its own copy of the value.
        sqlite3_bind_text(query, 1, conversation, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(query) == SQLITE_ROW, let value = sqlite3_column_text(query, 0) else { return nil }
        return Self.pid(in: String(cString: value))
    }

    /// From "pid:123:<uuid>".
    static func pid(in process: String) -> Int32? {
        let parts = process.split(separator: ":")
        return parts.count > 1 && parts[0] == "pid" ? Int32(parts[1]) : nil
    }
}
