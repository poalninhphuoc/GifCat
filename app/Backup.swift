// Sao lưu cả thư viện ra một file zip, và gộp lại. Không biết gì về Model, để thử riêng được.
import Foundation

enum Backup {
    /// Thư mục và đuôi file được phép; thứ khác trong zip thì bỏ qua.
    static let folders: [(path: String, exts: Set<String>)] = [
        ("gif", ["gif"]), ("mp4", ["mp4"]), ("sticker", ["webm"]), ("img", ["png"]),
        (".hidden/gif", ["gif"]), (".hidden/mp4", ["mp4"]), (".hidden/sticker", ["webm"]), (".hidden/img", ["png"]),
    ]
    /// Cài đặt được mang theo. Token Telegram nằm trong Keychain nên không có ở đây.
    static let keys = ["maxMB", "autoPush", "removeBG", "stickerMode", "appearance", "packTitle", "emoji", "emojiByName", "packNames",
                       "legacyPacks", "tgUser", "videoList", "vaultMinutes", "notch", "menuBar", "notify"]

    struct Report: Sendable {
        var added = 0, skipped = 0
        var vaultSkipped = false, vaultAdded = false
        /// File bỏ qua vì đang nằm trong khu ẩn.
        var hidden = 0
    }

    static func hasHidden(_ root: URL) -> Bool {
        folders.contains { $0.path.hasPrefix(".hidden") && !plain(root.appendingPathComponent($0.path), $0.exts).isEmpty }
    }

    /// Chỉ file thường: bỏ link và thư mục con.
    private static func plain(_ folder: URL, _ exts: Set<String>) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])) ?? []
        return all.filter {
            let v = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return v?.isRegularFile == true && v?.isSymbolicLink != true && exts.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasSuffix(".tmp.gif")
        }
    }

    private static func ditto(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw AppError(String(localized: "Không đọc hoặc ghi được file sao lưu.")) }
    }

    private static func temp() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }

    /// `book`: bản chép của gitcat.db, `settings`: file plist cài đặt.
    static func create(root: URL, book: (URL) -> Bool, settings: Data, to zip: URL) throws {
        let fm = FileManager.default, work = try temp()
        defer { try? fm.removeItem(at: work) }
        let stage = work.appendingPathComponent("GifCat")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        guard book(stage.appendingPathComponent("gitcat.db")) else { throw AppError(String(localized: "Không chép được sổ theo dõi.")) }
        try settings.write(to: stage.appendingPathComponent("settings.plist"))
        for f in folders + [("vault", ["bin", "json"])] {
            let from = plain(root.appendingPathComponent(f.path), f.exts)
            guard !from.isEmpty else { continue }
            let to = stage.appendingPathComponent(f.path)
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            for u in from { try fm.copyItem(at: u, to: to.appendingPathComponent(u.lastPathComponent)) } // cùng ổ thì chép tức thì
        }
        let made = work.appendingPathComponent("xong.zip")
        try ditto(["-c", "-k", "--norsrc", stage.path, made.path])
        if fm.fileExists(atPath: zip.path) { _ = try fm.replaceItemAt(zip, withItemAt: made) } else { try fm.moveItem(at: made, to: zip) }
    }

    /// Chỉ thêm thứ còn thiếu. Đang có khu ẩn thì không đụng tới nó.
    /// `hidden`: tên các mục đang ở khu ẩn; bản sao lưu cũ có thể còn bản thường của chúng, không được đưa về lại.
    static func restore(_ zip: URL, root: URL, hidden: Set<String> = [], merge: (_ book: URL, _ settings: [String: Any]) -> Void) throws -> Report {
        let fm = FileManager.default, stage = try temp()
        defer { try? fm.removeItem(at: stage) }
        try ditto(["-x", "-k", "--norsrc", zip.path, stage.path])
        let book = stage.appendingPathComponent("gitcat.db")
        guard fm.fileExists(atPath: book.path), (try? Data(contentsOf: book, options: .mappedIfSafe))?.starts(with: Data("SQLite format 3".utf8)) == true else {
            throw AppError(String(localized: "Đây không phải file sao lưu của GifCat."))
        }
        var report = Report()
        let vault = plain(stage.appendingPathComponent("vault"), ["bin", "json"])
        var list = folders
        if vault.contains(where: { $0.lastPathComponent == "meta.json" }) {
            if fm.fileExists(atPath: root.appendingPathComponent("vault/meta.json").path) { report.vaultSkipped = true }
            else { list.append(("vault", ["bin", "json"])); report.vaultAdded = true }
        }
        for f in list {
            let to = root.appendingPathComponent(f.path)
            // meta.json chép sau cùng: có nó nghĩa là khu ẩn đã đủ
            for u in plain(stage.appendingPathComponent(f.path), f.exts).sorted(by: { a, _ in a.pathExtension == "bin" }) {
                if f.path != "vault", hidden.contains(u.deletingPathExtension().lastPathComponent) { report.hidden += 1; continue }
                let target = to.appendingPathComponent(u.lastPathComponent)
                if fm.fileExists(atPath: target.path) { report.skipped += 1; continue }
                try fm.createDirectory(at: to, withIntermediateDirectories: true)
                try fm.copyItem(at: u, to: target)
                report.added += 1
            }
        }
        let raw = (try? Data(contentsOf: stage.appendingPathComponent("settings.plist"))) ?? Data()
        let settings = (try? PropertyListSerialization.propertyList(from: raw, format: nil)) as? [String: Any] ?? [:]
        // Sổ và emoji cũng không được nhắc lại tên đã ẩn, trừ khi thư viện đang có một file khác trùng tên
        let secret = hidden.filter { name in
            !["gif/\(name).gif", "mp4/\(name).mp4", "sticker/\(name).webm", "img/\(name).png"].contains { fm.fileExists(atPath: root.appendingPathComponent($0).path) }
        }
        var wanted = settings.filter { keys.contains($0.key) }
        if !secret.isEmpty {
            let copy = Store(book)
            secret.forEach(copy.forget)
            if let emoji = wanted["emojiByName"] as? [String: String] { wanted["emojiByName"] = emoji.filter { !secret.contains($0.key) } }
        }
        merge(book, wanted)
        // Khoá Touch ID gắn với chip của máy cũ
        if report.vaultAdded { try? Vault(root: root).disableTouch() }
        return report
    }

    static func settings(_ store: UserDefaults = .standard) -> Data {
        let all = Dictionary(uniqueKeysWithValues: keys.compactMap { k in store.object(forKey: k).map { (k, $0) } })
        return (try? PropertyListSerialization.data(fromPropertyList: all, format: .binary, options: 0)) ?? Data()
    }

    /// Mục đang có giữ nguyên; bảng và danh sách thì gộp thêm phần thiếu.
    static func apply(_ settings: [String: Any], to store: UserDefaults = .standard) {
        for (k, v) in settings {
            switch (store.object(forKey: k), v) {
            case (nil, _): store.set(v, forKey: k)
            case (let now as [String: String], let old as [String: String]): store.set(now.merging(old) { a, _ in a }, forKey: k)
            case (let now as [String], let old as [String]): store.set(Array(Set(now + old)).sorted(), forKey: k)
            default: break
            }
        }
    }
}
