// Chạy bằng ./tests/run.sh. Không gọi ra mạng: Telegram được giả lập.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

// MARK: Đọc link

check(XDownload.tweetID("https://x.com/ai/status/1234567890123") == "1234567890123", "lấy được ID bài đăng X")
check(XDownload.tweetID("https://example.com/ai/status/1234567890123") == nil, "không nhận link trang khác")

let a = try await XDownload.list("https://a.example/x/video.mp4")[0].name
let b = try await XDownload.list("https://b.example/y/video.mp4")[0].name
let again = try await XDownload.list("https://a.example/x/video.mp4")[0].name
check(a != b && a == again, "hai link trùng tên file ra hai tên khác nhau")

for link in ["https://a.example/..%2F..%2Fxau.mp4", "https://a.example/a%2Fb.mp4"] {
    let bad = try await XDownload.list(link)[0].name
    check(!bad.contains("/") && !bad.hasPrefix("."), "tên file từ link không thoát khỏi thư mục: \(bad)")
}
check(a.hasPrefix("video-"), "link thường giữ tên như cũ")

// MARK: Địa chỉ gói sticker

func pack(_ title: String, _ stored: [String: String] = [:], _ legacy: Set<String> = []) -> String {
    Telegram.packName(title, bot: "b", stored: stored, legacy: legacy)
}
let titles = ["Mèo", "Mẹo", "Mo", "Đẹp", "Dẹp", "Mèo đen", "Mèođen", "狗", "猫"]
check(Set(titles.map { pack($0) }).count == titles.count, "tên khác nhau ra gói khác nhau")
check(titles.allSatisfy { pack($0).range(of: #"^[a-z](?!.*__)[a-z0-9_]*_by_b$"#, options: .regularExpression) != nil },
      "địa chỉ gói đúng luật của Telegram")
check(pack("Mèo") == pack("Mèo".decomposedStringWithCanonicalMapping), "hai kiểu gõ dấu ra cùng một gói")
check(pack("GifCat") == "gifcat_by_b", "tên không dấu giữ địa chỉ như cũ")
check(pack("Mèo", [:], ["Mèo"]) == "mo_by_b", "gói đã đẩy từ bản cũ giữ địa chỉ")
check(pack("Mo", [:], ["Mèo"]) != "mo_by_b", "gói mới không đè gói cũ")
check(pack("A", ["B": "a_by_b"]) != "a_by_b", "đổi tên A thành B rồi tạo lại A ra gói khác")
check(pack("B", ["B": "a_by_b"]) == "a_by_b", "gói đã đổi tên giữ địa chỉ")
check(pack("A", ["A": "a_by_botcu"]) == "a_by_b", "đổi bot thì tính lại địa chỉ")

// MARK: Sổ theo dõi

let db = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("gifcat-test-\(UUID().uuidString).db")
defer { try? FileManager.default.removeItem(at: db) }
let store = Store(db)
store.addPushed("meo", pack: "A")
check(store.isPushed("meo", pack: "A") && !store.isPushed("meo", pack: "B"), "dấu đã đẩy tính theo từng gói")
store.renamePack("A", to: "B")
check(store.isPushed("meo", pack: "B"), "đổi tên gói giữ dấu đã đẩy")
store.addCategory("Mèo")
store.addTag("meo", "Mèo")
store.renameCategory("Mèo", to: "Cún")
check(store.members("Cún") == ["meo"], "đổi tên loại giữ ảnh trong loại")
store.removeCategory("Cún")
check(store.categories().isEmpty && store.members("Cún").isEmpty, "xoá loại bỏ cả nhãn")

// MARK: GIF nghi trùng

let samples = URL(fileURLWithPath: "app/samples")
let prints = (1...5).map { Similar.fingerprint(samples.appendingPathComponent("mau-\($0).gif")) }
check(prints.allSatisfy { !$0.isEmpty } && Similar.groups(prints).isEmpty, "các GIF khác nhau không bị gom")
let cut = Array(prints[0].dropFirst(prints[0].count / 2))
check(Similar.groups(prints + [cut]) == [[0, 5]], "bản cắt ngắn gom với bản gốc")
check(Similar.groups([prints[0], cut], names: ["meo", "meo-cat154551"]).isEmpty, "đoạn tự cắt không bị coi là trùng với ảnh gốc")
check(Similar.groups([prints[0], cut], names: ["meo", "khac-cat154551"]) == [[0, 1]], "đoạn cắt của ảnh khác vẫn bị dò")
if let small = ProcessInfo.processInfo.environment["SMALL_GIF"] {
    let resized = Similar.fingerprint(URL(fileURLWithPath: small))
    check(Similar.groups(prints + [resized]) == [[0, 5]], "bản đổi cỡ gom với bản gốc")
}

// MARK: Telegram bận

final class Fake: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let body = Fake.replies.isEmpty ? "{}" : Fake.replies.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [Fake.self]
let busy = #"{"ok":false,"error_code":429,"description":"Too Many Requests","parameters":{"retry_after":7}}"#
let fine = #"{"ok":true,"result":{"username":"meo_bot"}}"#

var telegram = Telegram(token: "1:test", session: URLSession(configuration: config))
nonisolated(unsafe) var waited: [Int] = []
telegram.wait = { waited.append($0) }

Fake.replies = [busy, fine]
let name = try? await telegram.botName()
check(name == "meo_bot" && waited == [7], "bị 429 thì đợi đúng số giây rồi gửi lại")

waited = []
Fake.replies = [busy, busy, busy, busy, fine]
let gaveUp = try? await telegram.botName()
check(gaveUp == nil && waited.count == 3, "bận mãi thì dừng sau 3 lần")

exit(failures == 0 ? 0 : 1)
