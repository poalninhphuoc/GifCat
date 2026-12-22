import Foundation
import CryptoKit
import Security

/// Một gói sticker đang nằm trên Telegram.
struct StickerSet {
    struct Sticker: Identifiable {
        let id: String      // file_unique_id, không đổi
        let fileID: String
        let thumbID: String?
        let emoji: String
    }
    let title: String
    let stickers: [Sticker]
}

/// Địa chỉ gọi Telegram có chứa token, nên app không giữ cache mạng trên đĩa.
enum NetCache {
    static let old = ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"]

    /// Gọi khi mở app, trước lần dùng mạng đầu tiên. Xoá luôn cache của bản cũ, vì token đã nằm trong đó.
    static func turnOff(folder: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first.flatMap { root in
        Bundle.main.bundleIdentifier.map { root.appendingPathComponent($0) }
    }) {
        URLCache.shared = URLCache(memoryCapacity: 8 << 20, diskCapacity: 0)
        guard let folder else { return }
        for name in old { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}

/// Gọi Bot API của Telegram: đưa video sticker (.webm) vào gói và quản lý gói.
struct Telegram {
    let token: String
    var session: URLSession = Self.quiet
    /// Không ghi địa chỉ, câu trả lời hay cookie ra đĩa.
    static let quiet: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    /// Cách đợi khi Telegram bảo gửi chậm lại (giây). Ném lỗi để bỏ cuộc.
    var wait: @MainActor (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    private func call(_ method: String, _ fields: [String: String], file: URL? = nil) async throws -> Any {
        guard token.range(of: #"^\d+:[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw AppError(String(localized: "Token bot không đúng định dạng."))
        }
        var req = URLRequest(url: URL(string: "https://api.telegram.org/bot\(token)/\(method)")!)
        // Lệnh không có tham số thì gọi trơn: gói multipart rỗng bị Telegram trả 400 không nội dung
        if !fields.isEmpty || file != nil {
            req.httpMethod = "POST"
            let boundary = "gitcat-\(UUID().uuidString)"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            func add(_ s: String) { body.append(Data(s.utf8)) }
            for (k, v) in fields {
                add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
            }
            if let file {
                add("--\(boundary)\r\nContent-Disposition: form-data; name=\"f\"; filename=\"\(file.pathExtension == "jpg" ? "photo.jpg" : "sticker.webm")\"\r\nContent-Type: \(file.pathExtension == "jpg" ? "image/jpeg" : "video/webm")\r\n\r\n")
                body.append(try Data(contentsOf: file))
                add("\r\n")
            }
            add("--\(boundary)--\r\n")
            req.httpBody = body
        }
        var retries = 3
        while true {
            let data: Data
            do { (data, _) = try await session.data(for: req) }
            catch { throw AppError(String(localized: "Không kết nối được Telegram.")) } // không để lộ URL chứa token
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AppError(String(localized: "Telegram trả về dữ liệu lạ."))
            }
            if json["ok"] as? Bool == true, let result = json["result"] { return result }
            // Bị giới hạn tốc độ (429): đợi đúng số giây Telegram yêu cầu rồi gửi lại, quá lâu thì thôi
            if retries > 0, json["error_code"] as? Int == 429,
               let seconds = (json["parameters"] as? [String: Any])?["retry_after"] as? Int, seconds <= 120 {
                retries -= 1
                try await wait(max(seconds, 1))
                continue
            }
            throw AppError(json["description"] as? String ?? String(localized: "Telegram báo lỗi."))
        }
    }

    func botName() async throws -> String {
        guard let me = try await call("getMe", [:]) as? [String: Any], let name = me["username"] as? String
        else { throw AppError(String(localized: "Không đọc được tên bot.")) }
        return name
    }

    /// ID của người vừa nhắn cho bot.
    func lastSender() async throws -> Int {
        let updates = try await call("getUpdates", [:]) as? [[String: Any]] ?? []
        for u in updates.reversed() {
            if let m = u["message"] as? [String: Any], let from = m["from"] as? [String: Any],
               let id = from["id"] as? Int { return id }
        }
        throw AppError(String(localized: "Chưa thấy tin nhắn. Mở bot trên Telegram, bấm Start rồi thử lại."))
    }

    /// Địa chỉ gói trên Telegram cho tên `title`. Gói đã có địa chỉ thì giữ nguyên; gói đã đẩy từ bản cũ
    /// (`legacy`) dùng cách tính cũ; gói mới không được trùng địa chỉ của gói khác.
    static func packName(_ title: String, bot: String, stored: [String: String], legacy: Set<String>) -> String {
        let ours = { (name: String) in name.lowercased().hasSuffix("_by_\(bot)".lowercased()) }
        if let name = stored[title], ours(name) { return name }
        if legacy.contains(title) { return legacySetName(title, bot: bot) }
        // Telegram không phân biệt hoa thường trong địa chỉ gói
        let taken = Set((stored.filter { $0.key != title }.map(\.value)
            + legacy.filter { $0 != title }.map { legacySetName($0, bot: bot) }).map { $0.lowercased() })
        var name = setName(title, bot: bot)
        var n = 0
        while taken.contains(name.lowercased()) {
            n += 1
            name = setName(title, bot: bot, salt: "\(n)")
        }
        return name
    }

    /// Tên chỉ có chữ và số không dấu thì dùng luôn. Còn lại bỏ dấu và thêm mã riêng của tên,
    /// để "Mèo", "Mẹo" và "Mo" không rơi vào cùng một gói.
    static func setName(_ title: String, bot: String, salt: String = "") -> String {
        let plain = title.lowercased()
        if salt.isEmpty, plain.count <= 20, plain.first?.isLetter == true,
           plain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            return "\(plain)_by_\(bot)"
        }
        var slug = plain.replacingOccurrences(of: "đ", with: "d")
            .folding(options: .diacriticInsensitive, locale: nil)
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if slug.first?.isLetter != true { slug = "s" + slug }
        // precomposed: cùng một tên gõ theo hai kiểu dấu vẫn ra cùng mã
        let digest = SHA256.hash(data: Data((title.precomposedStringWithCanonicalMapping + salt).utf8))
        let mark = digest.prefix(3).map { String(format: "%02x", $0) }.joined()
        return "\(slug.prefix(13))_\(mark)_by_\(bot)"
    }

    /// Cách tính của bản 1.0: bỏ hẳn ký tự có dấu. Chỉ còn dùng cho gói đã đẩy từ trước.
    static func legacySetName(_ base: String, bot: String) -> String {
        var clean = base.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if clean.first?.isLetter != true { clean = "s" + clean }
        return "\(clean.prefix(20))_by_\(bot)"
    }

    /// Bot nhắn cho bạn sticker mới nhất và link cả bộ.
    func sendPack(_ pack: URL, to user: Int, added: Int) async throws {
        let set = try await call("getStickerSet", ["name": pack.lastPathComponent]) as? [String: Any]
        if let last = (set?["stickers"] as? [[String: Any]])?.last?["file_id"] as? String {
            _ = try await call("sendSticker", ["chat_id": "\(user)", "sticker": last])
        }
        _ = try await call("sendMessage",
                           ["chat_id": "\(user)", "text": String(localized: "Vừa thêm \(added) sticker. Cả bộ: \(pack.absoluteString)")])
    }

    /// Đổi ảnh đại diện của bot.
    func setPhoto(_ jpg: URL) async throws {
        _ = try await call("setMyProfilePhoto", ["photo": #"{"type":"static","photo":"attach://f"}"#], file: jpg)
    }

    // MARK: Quản lý gói (bot chỉ sửa được gói do chính nó tạo)

    /// nil nếu gói chưa có trên Telegram.
    func stickerSet(_ name: String) async throws -> StickerSet? {
        let result: Any
        do { result = try await call("getStickerSet", ["name": name]) }
        catch let e as AppError where e.message.contains("STICKERSET_INVALID") { return nil }
        guard let set = result as? [String: Any], let title = set["title"] as? String
        else { throw AppError(String(localized: "Telegram trả về dữ liệu lạ.")) }
        let stickers = (set["stickers"] as? [[String: Any]] ?? []).compactMap { s -> StickerSet.Sticker? in
            guard let id = s["file_unique_id"] as? String, let file = s["file_id"] as? String else { return nil }
            return .init(id: id, fileID: file, thumbID: (s["thumbnail"] as? [String: Any])?["file_id"] as? String,
                         emoji: s["emoji"] as? String ?? "")
        }
        return StickerSet(title: title, stickers: stickers)
    }

    /// Tải một file (ảnh thu nhỏ của sticker) về bộ nhớ.
    func download(_ fileID: String) async throws -> Data {
        guard let info = try await call("getFile", ["file_id": fileID]) as? [String: Any],
              let path = info["file_path"] as? String,
              let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)")
        else { throw AppError(String(localized: "Telegram trả về dữ liệu lạ.")) }
        do { return try await session.data(from: url).0 }
        catch { throw AppError(String(localized: "Không kết nối được Telegram.")) } // không để lộ URL chứa token
    }

    func renameSet(_ name: String, title: String) async throws {
        _ = try await call("setStickerSetTitle", ["name": name, "title": title])
    }

    func deleteSet(_ name: String) async throws {
        _ = try await call("deleteStickerSet", ["name": name])
    }

    func deleteSticker(_ fileID: String) async throws {
        _ = try await call("deleteStickerFromSet", ["sticker": fileID])
    }

    func setStickerEmoji(_ fileID: String, emoji: String) async throws {
        let list = String(decoding: try JSONSerialization.data(withJSONObject: [emoji]), as: UTF8.self)
        _ = try await call("setStickerEmojiList", ["sticker": fileID, "emoji_list": list])
    }

    func moveToFront(_ fileID: String) async throws {
        _ = try await call("setStickerPositionInSet", ["sticker": fileID, "position": "0"])
    }

    /// Thêm vào gói `name`; gói chưa có thì tạo. Trả về link gói.
    func push(_ file: URL, user: Int, name: String, packTitle: String, emoji: String) async throws -> URL {
        let sticker: [String: Any] = ["sticker": "attach://f", "format": "video", "emoji_list": [emoji]]
        func json(_ o: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes), as: UTF8.self) }
        let exists: Bool
        do { _ = try await call("getStickerSet", ["name": name]); exists = true }
        catch let e as AppError where e.message.contains("STICKERSET_INVALID") { exists = false }
        if exists {
            _ = try await call("addStickerToSet",
                               ["user_id": "\(user)", "name": name, "sticker": try json(sticker)], file: file)
        } else {
            _ = try await call("createNewStickerSet",
                               ["user_id": "\(user)", "name": name, "title": packTitle,
                                "stickers": try json([sticker])], file: file)
        }
        return URL(string: "https://t.me/addstickers/\(name)")!
    }
}

/// Token nằm trong Keychain của máy, không ghi ra file.
enum TokenStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.gitcat.telegram",
        kSecAttrAccount as String: "bot-token",
    ]
    static func load() -> String {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    static func save(_ token: String) {
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}
