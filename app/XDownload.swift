import Foundation
import CryptoKit

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Tải mp4 từ link bài đăng X (Twitter) hoặc link .mp4 trực tiếp vào thư mục cho sẵn.
enum XDownload {
    static func tweetID(_ text: String) -> String? {
        if text.count >= 10, text.allSatisfy(\.isNumber) { return text }
        guard let u = URL(string: text), let host = u.host()?.lowercased(),
              ["x.com", "twitter.com", "www.x.com", "www.twitter.com", "mobile.twitter.com"].contains(host)
        else { return nil }
        let parts = u.pathComponents
        guard let i = parts.firstIndex(of: "status"), i + 1 < parts.count,
              parts[i + 1].allSatisfy(\.isNumber) else { return nil }
        return parts[i + 1]
    }

    struct Media: Identifiable {
        let url: URL
        let thumb: URL?
        let name: String
        let label: String
        /// Ảnh tĩnh (không phải video): sau khi tải sẽ đổi thành GIF để làm sticker
        var image = false
        var id: URL { url }
        /// Đuôi file khi lưu tạm
        var fileExt: String {
            guard image else { return "mp4" }
            let e = url.pathExtension.lowercased()
            return ["png", "webp"].contains(e) ? e : "jpg"
        }
    }

    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp"]

    /// Link ảnh trực tiếp (…/anh.jpg) hoặc ảnh trên máy chủ ảnh của X.
    static func isImageLink(_ u: URL) -> Bool {
        guard u.scheme == "https" else { return false }
        if imageExts.contains(u.pathExtension.lowercased()) { return true }
        return u.host() == "pbs.twimg.com" && u.path.hasPrefix("/media/")
    }

    /// Liệt kê video/GIF của một link, chưa tải gì.
    static func list(_ link: String, session: URLSession = .shared) async throws -> [Media] {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = tweetID(text) { return try await tweet(id, session: session) }
        if let u = URL(string: text), u.scheme == "https", u.pathExtension.lowercased() == "mp4" {
            // Nhiều link cùng tên file (video.mp4…), nên thêm mã riêng của link để không bị coi là đã tải
            let mark = SHA256.hash(data: Data(u.absoluteString.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            return [Media(url: u, thumb: nil, name: "\(fileName(u))-\(mark)", label: "MP4")]
        }
        if let u = URL(string: text), isImageLink(u) {
            let mark = SHA256.hash(data: Data(u.absoluteString.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            let ext = imageExts.contains(u.pathExtension.lowercased()) ? u.pathExtension.lowercased() : "jpg"
            var direct = u
            if u.host() == "pbs.twimg.com", var c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.queryItems == nil {
                c.queryItems = [URLQueryItem(name: "format", value: ext), URLQueryItem(name: "name", value: "large")]
                direct = c.url ?? u
            }
            return [Media(url: direct, thumb: direct, name: "\(fileName(u))-\(mark)", label: String(localized: "ẢNH"), image: true)]
        }
        throw AppError(String(localized: "Link không đúng. Dán link bài đăng X (…/status/…), link .mp4 hoặc link ảnh."))
    }

    /// Tên file lấy từ link. `%2F` trong link thành dấu "/", để nguyên thì file bị ghi ra ngoài thư mục.
    private static func fileName(_ url: URL) -> String {
        let cleaned = url.deletingPathExtension().lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
            .joined(separator: "-")
            .drop { $0 == "." }
        // Tên quá dài thì hệ thống không tạo được file
        return cleaned.isEmpty ? "video" : String(cleaned.prefix(80))
    }

    private static func tweet(_ id: String, session: URLSession) async throws -> [Media] {
        // X đã chặn (403) đường syndication cũ, nên thử lần lượt các nguồn, nguồn nào đọc được bài thì dùng
        var json: [String: Any]?
        let api = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(id)&token=a&lang=en")!
        if let (data, _) = try? await session.data(from: api),
           let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           j["__typename"] as? String == "Tweet" { json = j }
        if json == nil { json = await fxTweet(id, session: session) }
        guard let json else {
            throw AppError(String(localized: "Không đọc được bài đăng (bài riêng tư, đã xoá, giới hạn tuổi hoặc X đang chặn)."))
        }
        let user = ((json["user"] as? [String: Any])?["screen_name"] as? String ?? "x")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
        var out: [Media] = []
        for media in json["mediaDetails"] as? [[String: Any]] ?? [] {
            if media["type"] as? String == "photo" {
                guard let s = media["media_url_https"] as? String, var c = URLComponents(string: s),
                      c.scheme == "https", c.host == "pbs.twimg.com" else { continue }
                let ext = (c.path as NSString).pathExtension.lowercased()
                c.queryItems = [URLQueryItem(name: "format", value: imageExts.contains(ext) ? ext : "jpg"), URLQueryItem(name: "name", value: "large")]
                guard let url = c.url else { continue }
                let info = media["original_info"] as? [String: Any]
                let size = "\(info?["width"] as? Int ?? 0)x\(info?["height"] as? Int ?? 0)"
                var name = "\(user)-\(id)-photo-\(size)"
                let same = out.filter { $0.name == name || $0.name.hasPrefix(name + "_") }.count
                if same > 0 { name += "_\(same)" }
                out.append(Media(url: url, thumb: url, name: name, label: "\(String(localized: "ẢNH")) \(size)", image: true))
                continue
            }
            let variants = (media["video_info"] as? [String: Any])?["variants"] as? [[String: Any]] ?? []
            let best = variants
                .filter { $0["content_type"] as? String == "video/mp4" }
                .max { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }
            guard let s = best?["url"] as? String, let url = URL(string: s),
                  url.scheme == "https", url.host() == "video.twimg.com" else { continue }
            let info = media["original_info"] as? [String: Any]
            let size = "\(info?["width"] as? Int ?? 0)x\(info?["height"] as? Int ?? 0)"
            let kind = media["type"] as? String == "animated_gif" ? "gif" : "video"
            // Trùng cỡ trong cùng bài thì thêm _1, _2 (giống tên các file đã tải trước đây)
            var name = "\(user)-\(id)-\(kind)-\(size)"
            let same = out.filter { $0.name == name || $0.name.hasPrefix(name + "_") }.count
            if same > 0 { name += "_\(same)" }
            let thumb = (media["media_url_https"] as? String).flatMap(URL.init(string:))
            out.append(Media(url: url, thumb: thumb, name: name, label: "\(kind.uppercased()) \(size)"))
        }
        if out.isEmpty { throw AppError(String(localized: "Bài đăng này không có video, GIF hay ảnh.")) }
        return out
    }

    /// Nguồn dự phòng (api.fxtwitter.com), đổi về cùng dạng với syndication để dùng chung đoạn đọc phía trên.
    private static func fxTweet(_ id: String, session: URLSession) async -> [String: Any]? {
        guard let url = URL(string: "https://api.fxtwitter.com/i/status/\(id)"),
              let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tweet = root["tweet"] as? [String: Any] else { return nil }
        let items = (tweet["media"] as? [String: Any])?["all"] as? [[String: Any]] ?? []
        let details: [[String: Any]] = items.compactMap { m in
            let type = m["type"] as? String
            if type == "photo" {
                return ["type": "photo", "media_url_https": m["url"] as Any,
                        "original_info": ["width": m["width"] as Any, "height": m["height"] as Any]]
            }
            guard type == "video" || type == "gif" else { return nil }
            return [
                "type": type == "gif" ? "animated_gif" : "video",
                "media_url_https": m["thumbnail_url"] as Any,
                "original_info": ["width": m["width"] as Any, "height": m["height"] as Any],
                "video_info": ["variants": m["variants"] as Any],
            ]
        }
        let name = (tweet["author"] as? [String: Any])?["screen_name"] as Any
        return ["user": ["screen_name": name], "mediaDetails": details]
    }

    /// Tải một mục vào thư mục (bỏ qua nếu đã có).
    static func save(_ media: Media, into folder: URL, session: URLSession = .shared) async throws -> URL {
        let file = folder.appendingPathComponent(media.name + "." + media.fileExt)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let (tmp, response) = try await session.download(from: media.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AppError(String(localized: "Tải video thất bại.")) }
        try FileManager.default.moveItem(at: tmp, to: file)
        return file
    }
}
