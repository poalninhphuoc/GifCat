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
