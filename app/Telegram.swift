import Foundation
import Security

/// Gọi Bot API của Telegram để đưa video sticker (.webm) vào gói sticker.
struct Telegram {
    let token: String
    var session: URLSession = .shared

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
        let data: Data
        do { (data, _) = try await session.data(for: req) }
        catch { throw AppError(String(localized: "Không kết nối được Telegram.")) } // không để lộ URL chứa token
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError(String(localized: "Telegram trả về dữ liệu lạ."))
        }
        if json["ok"] as? Bool == true, let result = json["result"] { return result }
        throw AppError(json["description"] as? String ?? String(localized: "Telegram báo lỗi."))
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

    static func setName(_ base: String, bot: String) -> String {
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

    /// Thêm vào gói; gói chưa có thì tạo. Trả về link gói.
    func push(_ file: URL, user: Int, packTitle: String, emoji: String) async throws -> URL {
        let name = Self.setName(packTitle, bot: try await botName())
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
