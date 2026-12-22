import Foundation
import SQLite3

/// Sổ theo dõi trong gitcat.db: GIF nào đã có, sticker nào đã đẩy lên gói Telegram nào, ảnh thuộc loại nào.
final class Store {
    private var db: OpaquePointer?

    init(_ file: URL) {
        if sqlite3_open(file.path, &db) != SQLITE_OK { sqlite3_close(db); db = nil }
        // Dòng đã xoá thì ghi đè luôn, để tên ảnh chuyển vào khu ẩn không còn sót trong file
        run("PRAGMA secure_delete = ON")
        run("CREATE TABLE IF NOT EXISTS gif(name TEXT PRIMARY KEY, added TEXT NOT NULL DEFAULT (datetime('now','localtime')))")
        run("CREATE TABLE IF NOT EXISTS pushed(pack TEXT NOT NULL, name TEXT NOT NULL, at TEXT NOT NULL DEFAULT (datetime('now','localtime')), PRIMARY KEY(pack, name))")
        // Mã sticker trên Telegram, để gỡ khỏi gói thì bỏ luôn dấu "đã đẩy" (bản cũ chưa có cột này)
        run("ALTER TABLE pushed ADD COLUMN uid TEXT")
        // Loại do người dùng tự đặt. Một ảnh có thể thuộc nhiều loại.
        run("CREATE TABLE IF NOT EXISTS category(name TEXT PRIMARY KEY)")
        run("CREATE TABLE IF NOT EXISTS tag(category TEXT NOT NULL, gif TEXT NOT NULL, PRIMARY KEY(category, gif))")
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
    func setUID(_ uid: String, name: String, pack: String) { run("UPDATE pushed SET uid = ? WHERE pack = ? AND name = ?", [uid, pack, name]) }
    func removeUID(_ uid: String, pack: String) { run("DELETE FROM pushed WHERE pack = ? AND uid = ?", [pack, uid]) }
    func packTitles() -> [String] { run("SELECT DISTINCT pack FROM pushed ORDER BY pack") }
    func renamePack(_ old: String, to new: String) { run("UPDATE OR REPLACE pushed SET pack = ? WHERE pack = ?", [new, old]) }
    func removePack(_ pack: String) { run("DELETE FROM pushed WHERE pack = ?", [pack]) }
    func pushedNames() -> Set<String> { Set(run("SELECT name FROM pushed")) }

    func categories() -> [String] { run("SELECT name FROM category") }
    func members(_ category: String) -> Set<String> { Set(run("SELECT gif FROM tag WHERE category = ?", [category])) }
    func addCategory(_ name: String) { run("INSERT OR IGNORE INTO category(name) VALUES(?)", [name]) }
    func renameCategory(_ old: String, to new: String) {
        run("UPDATE category SET name = ? WHERE name = ?", [new, old])
        run("UPDATE OR REPLACE tag SET category = ? WHERE category = ?", [new, old])
    }
    func removeCategory(_ name: String) {
        run("DELETE FROM tag WHERE category = ?", [name])
        run("DELETE FROM category WHERE name = ?", [name])
    }
    func addTag(_ gif: String, _ category: String) { run("INSERT OR IGNORE INTO tag(category, gif) VALUES(?, ?)", [category, gif]) }
    func removeTag(_ gif: String, _ category: String) { run("DELETE FROM tag WHERE category = ? AND gif = ?", [category, gif]) }

    // MARK: Khu ẩn và sao lưu

    /// Dấu đã đẩy của một ảnh.
    struct PushedMark: Codable, Equatable { var pack, uid, at: String }

    func marks(_ name: String) -> [PushedMark] {
        run("SELECT pack || char(31) || ifnull(uid, '') || char(31) || at FROM pushed WHERE name = ?", [name]).compactMap {
            let p = $0.components(separatedBy: "\u{1f}")
            return p.count == 3 ? PushedMark(pack: p[0], uid: p[1], at: p[2]) : nil
        }
    }
    func categories(of name: String) -> [String] { run("SELECT category FROM tag WHERE gif = ?", [name]) }

    /// Bỏ mọi dấu vết của một ảnh khỏi sổ.
    func forget(_ name: String) {
        run("DELETE FROM gif WHERE name = ?", [name])
        run("DELETE FROM pushed WHERE name = ?", [name])
        run("DELETE FROM tag WHERE gif = ?", [name])
    }

    func restore(_ name: String, categories: [String], marks: [PushedMark]) {
        for c in categories { addCategory(c); addTag(name, c) }
        for m in marks {
            run("INSERT OR IGNORE INTO pushed(pack, name, at) VALUES(?, ?, ?)", [m.pack, name, m.at])
            if !m.uid.isEmpty { setUID(m.uid, name: name, pack: m.pack) }
        }
    }

    /// Chép sổ ra một file riêng, trọn vẹn dù app đang mở.
    func copy(to file: URL) -> Bool {
        run("VACUUM INTO ?", [file.path])
        return FileManager.default.fileExists(atPath: file.path)
    }

    /// Thêm những dòng còn thiếu từ một sổ khác; dòng đang có giữ nguyên.
    func merge(from file: URL) {
        run("ATTACH DATABASE ? AS old", [file.path])
        for table in ["gif(name, added)", "category(name)", "tag(category, gif)", "pushed(pack, name, at, uid)"] {
            let parts = table.split(separator: "(")
            run("INSERT OR IGNORE INTO main.\(table) SELECT \(parts[1].dropLast()) FROM old.\(parts[0])")
        }
        run("DETACH DATABASE old")
    }
}
