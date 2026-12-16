import Foundation
import SQLite3

/// Sổ theo dõi trong gitcat.db: GIF nào đã có, sticker nào đã đẩy lên gói Telegram nào.
final class Store {
    private var db: OpaquePointer?

    init(_ file: URL) {
        if sqlite3_open(file.path, &db) != SQLITE_OK { sqlite3_close(db); db = nil }
        run("CREATE TABLE IF NOT EXISTS gif(name TEXT PRIMARY KEY, added TEXT NOT NULL DEFAULT (datetime('now','localtime')))")
        run("CREATE TABLE IF NOT EXISTS pushed(pack TEXT NOT NULL, name TEXT NOT NULL, at TEXT NOT NULL DEFAULT (datetime('now','localtime')), PRIMARY KEY(pack, name))")
    }

    deinit { sqlite3_close(db) }

    @discardableResult
    private func run(_ sql: String, _ args: [String] = []) -> [String] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() { sqlite3_bind_text(st, Int32(i + 1), a, -1, transient) }
        var rows: [String] = []
        while sqlite3_step(st) == SQLITE_ROW {
            if let c = sqlite3_column_text(st, 0) { rows.append(String(cString: c)) }
        }
        return rows
    }

    func addGif(_ name: String) { run("INSERT OR IGNORE INTO gif(name) VALUES(?)", [name]) }
    func gifNames() -> Set<String> { Set(run("SELECT name FROM gif")) }

    func addPushed(_ name: String, pack: String) { run("INSERT OR IGNORE INTO pushed(pack, name) VALUES(?, ?)", [pack, name]) }
    func isPushed(_ name: String, pack: String) -> Bool {
        !run("SELECT 1 FROM pushed WHERE pack = ? AND name = ?", [pack, name]).isEmpty
    }
    func hasPack(_ pack: String) -> Bool { !run("SELECT 1 FROM pushed WHERE pack = ? LIMIT 1", [pack]).isEmpty }
    func pushedNames() -> Set<String> { Set(run("SELECT name FROM pushed")) }
}
