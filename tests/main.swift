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
let pic = try await XDownload.list("https://pbs.twimg.com/media/AbCdEf.jpg")
check(pic.count == 1 && pic[0].image && pic[0].fileExt == "jpg" && pic[0].url.query?.contains("name=large") == true, "nhận link ảnh của X")
check(XDownload.isImageLink(URL(string: "https://a.example/b/anh.PNG")!) && !XDownload.isImageLink(URL(string: "http://a.example/anh.png")!), "nhận link ảnh trực tiếp, chỉ https")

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

check(Telegram(token: "1:x").session.configuration.urlCache == nil, "gọi Telegram không dùng cache")
do {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("fsCachedData"), withIntermediateDirectories: true)
    for f in ["Cache.db", "Cache.db-wal", "fsCachedData/x", "giu-lai"] { try Data("bot1:abc".utf8).write(to: folder.appendingPathComponent(f)) }
    NetCache.turnOff(folder: folder)
    check(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["giu-lai"] && URLCache.shared.diskCapacity == 0, "xoá cache mạng cũ, không ghi cache ra đĩa nữa")
    try? FileManager.default.removeItem(at: folder)
}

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

// MARK: Khu ẩn

do {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("gifcat-vault-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    func put(_ path: String, _ text: String) throws {
        let u = root.appendingPathComponent(path)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }
    func has(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }
    func fails(_ work: () throws -> Void) -> Bool { do { try work(); return false } catch { return true } }
    /// Có file nào dưới thư mục còn chứa chữ này không.
    func leaks(_ text: String) -> Bool {
        let all = fm.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.contains { $0.lastPathComponent.contains(text) || (try? Data(contentsOf: $0))?.range(of: Data(text.utf8)) != nil }
    }
    for n in ["meo", "cho"] { try put("gif/\(n).gif", "ruot-\(n)-gif"); try put("mp4/\(n).mp4", "ruot-\(n)-mp4"); try put("sticker/\(n).webm", "ruot-\(n)-webm") }

    let v = Vault(root: root, rounds: 1000)
    check(fails { _ = try v.create(password: "ngan") } && !v.exists, "mật khẩu quá ngắn bị từ chối")
    let code = try v.create(password: "mật khẩu mèo")
    let mark = Store.PushedMark(pack: "Gói", uid: "u1", at: "2026-12-22 10:00:00")

    v.failBeforeIndex = true
    let broke = fails { try v.hide("meo", encrypt: true) } && fails { try v.hide("cho", encrypt: false) }
    v.failBeforeIndex = false
    let bins = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("vault").path).filter { $0.count > 20 }
    check(broke && has("gif/meo.gif") && has("mp4/meo.mp4") && has("gif/cho.gif") && has("sticker/cho.webm") && bins.isEmpty, "lỗi giữa chừng: bản gốc còn nguyên, không sót rác")

    try v.hide("meo", encrypt: true, categories: ["Mèo"], emoji: "🔥", marks: [mark])
    check(!has("gif/meo.gif") && !has("mp4/meo.mp4") && !leaks("ruot-meo") && !leaks("Mèo") && !leaks("🔥"), "mã hoá xong không còn bản thường hay tên loại trên ổ đĩa")
    try v.hide("cho", encrypt: false)
    check(!has("gif/cho.gif") && has(".hidden/gif/cho.gif"), "chỉ ẩn thì file dời sang .hidden")

    v.lock()
    check(v.entries.isEmpty && fails { try v.hide("cho", encrypt: true) }, "khoá rồi thì không xem hay cất được")
    check(fails { try v.open(password: "sai mật khẩu") } && !v.isOpen, "sai mật khẩu không mở được")
    try v.open(password: "mật khẩu mèo".decomposedStringWithCanonicalMapping)
    check(v.entries.count == 2, "đúng mật khẩu thì mở, gõ dấu kiểu nào cũng được")
    let e = v.entries.first { $0.name == "meo" }!
    check(try v.data(e, e.main!) == Data("ruot-meo-gif".utf8) && e.categories == ["Mèo"] && e.emoji == "🔥" && e.marks == [mark], "giải mã đúng nội dung, loại, emoji và dấu đã đẩy")

    try v.setPassword("mật khẩu mới")
    v.lock()
    check(fails { try v.open(password: "mật khẩu mèo") }, "đổi mật khẩu thì mật khẩu cũ hết dùng")
    check(fails { try v.open(recovery: "AAAA-BBBB") }, "sai mã khôi phục không mở được")
    try v.open(recovery: code.lowercased().replacingOccurrences(of: "-", with: " "))
    check(v.isOpen, "mở được bằng mã khôi phục")
    let code2 = try v.renewRecovery()
    v.lock()
    check(fails { try v.open(recovery: code) }, "đổi mã khôi phục thì mã cũ hết dùng")
    try v.open(recovery: code2)

    let bin = root.appendingPathComponent("vault/\(e.main!.stored)"), good = try Data(contentsOf: bin)
    var bad = good
    bad[bad.count - 20] ^= 1
    try bad.write(to: bin)
    check(fails { _ = try v.data(e, e.main!) } && fails { _ = try v.restore(e) } && v.entries.count == 2 && !has("gif/meo.gif"), "file bị sửa thì báo lỗi, không trả ra bản hỏng")
    try good.write(to: bin)

    try put("gif/meo.gif", "anh khac")
    let back = try v.restore(e)
    check(try back == "meo-2" && Data(contentsOf: root.appendingPathComponent("mp4/meo-2.mp4")) == Data("ruot-meo-mp4".utf8)
          && Data(contentsOf: root.appendingPathComponent("gif/meo.gif")) == Data("anh khac".utf8), "đưa ra lại không đè ảnh trùng tên")
    _ = try v.restore(v.entries.first { $0.name == "cho" }!)
    check(has("gif/cho.gif") && !has(".hidden/gif/cho.gif") && v.entries.isEmpty, "đưa mục chỉ ẩn ra lại")

    try put(".hidden/gif/lac.gif", "x")
    v.lock()
    try v.open(password: "mật khẩu mới")
    check(v.entries.map(\.name) == ["lac"], "file lạc trong .hidden được nhận lại")
    check(Vault.wait(after: 4) == 0 && Vault.wait(after: 5) == 30 && Vault.wait(after: 6) == 60 && Vault.wait(after: 99) == 900, "sai nhiều lần thì phải đợi lâu dần")
}

do {
    let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("gifcat-test-\(UUID().uuidString).db")
    let copy = file.appendingPathExtension("copy")
    defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: copy) }
    let s = Store(file)
    s.addGif("bimat-meo"); s.addPushed("bimat-meo", pack: "A"); s.setUID("u9", name: "bimat-meo", pack: "A")
    s.addCategory("Mèo"); s.addTag("bimat-meo", "Mèo")
    let marks = s.marks("bimat-meo"), tags = s.categories(of: "bimat-meo")
    check(s.copy(to: copy), "chép được sổ khi đang mở")
    s.forget("bimat-meo")
    check(try Data(contentsOf: file).range(of: Data("bimat-meo".utf8)) == nil, "sổ không còn sót tên ảnh đã ẩn")
    s.restore("bimat-meo", categories: tags, marks: marks)
    check(s.marks("bimat-meo") == marks && marks.first?.uid == "u9" && s.members("Mèo") == ["bimat-meo"], "trả lại đủ loại và dấu đã đẩy")
    let fresh = Store(file.appendingPathExtension("2"))
    defer { try? FileManager.default.removeItem(at: file.appendingPathExtension("2")) }
    fresh.merge(from: copy)
    check(fresh.marks("bimat-meo") == marks && fresh.gifNames() == ["bimat-meo"] && fresh.categories() == ["Mèo"], "gộp sổ từ bản sao lưu")
}

// MARK: Hàng đợi

do {
    let suite = "gifcat-test-\(UUID().uuidString)", box = UserDefaults(suiteName: suite)!
    defer { box.removePersistentDomain(forName: suite) }
    let list = JobList(store: box)
    list.add("https://x.com/a/status/1"); list.add("hong"); list.add("nhieu"); list.add("https://x.com/a/status/2")
    check(!list.add(" hong ") && list.jobs.count == 4, "link đang chờ không bị xếp hai lần")
    check(JobList(store: box).jobs == list.jobs, "mở lại app vẫn còn hàng đợi")
    var seen: [String] = []
    let work: (Job) async throws -> JobResult = { job in
        seen.append(job.link)
        if job.link == "hong" { throw AppError("lỗi mạng") }
        return job.link == "nhieu" && !job.all ? .choose(3) : .done
    }
    let first = await list.run(work)
    check(first?.done == 2 && first?.failed == 1 && seen.count == 4, "một link lỗi không chặn link sau")
    check(list.jobs.map(\.state) == [.failed, .choose] && list.jobs[0].note == "lỗi mạng", "giữ lại link lỗi và bài cần chọn")
    list.takeAll(list.jobs[1].id)
    _ = await list.run(work)
    check(list.jobs.map(\.link) == ["hong"], "lấy hết thì khỏi hỏi lại")
    list.remove(list.jobs[0].id)
    check(list.jobs.isEmpty && JobList(store: box).jobs.isEmpty, "bỏ được khỏi hàng đợi")
}

// MARK: Sao lưu

do {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("gifcat-saoluu-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let from = base.appendingPathComponent("cu"), to = base.appendingPathComponent("moi"), zip = base.appendingPathComponent("a.zip")
    func put(_ root: URL, _ path: String, _ text: String) throws {
        let u = root.appendingPathComponent(path)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }
    func read(_ root: URL, _ path: String) -> String? { (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }
    for (p, t) in [("gif/a.gif", "A"), ("gif/b mèo.gif", "B"), ("mp4/a.mp4", "V"), ("img/a.png", "P"), ("gif/x.tmp.gif", "dở"), ("gif/mat.gif", "bí mật"), ("linh-tinh.txt", "z")] { try put(from, p, t) }
    try fm.createSymbolicLink(at: from.appendingPathComponent("gif/link.gif"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
    let v = Vault(root: from, rounds: 1000)
    _ = try v.create(password: "mat khau 1")
    try v.hide("mat", encrypt: true)
    let old = Store(from.appendingPathComponent("gitcat.db"))
    old.addPushed("a", pack: "G"); old.addCategory("Mèo"); old.addTag("a", "Mèo")
    let settings = try PropertyListSerialization.data(fromPropertyList: ["emoji": "🔥", "emojiByName": ["a": "😂", "c": "👍"], "laLung": 1], format: .binary, options: 0)
    try Backup.create(root: from, book: { old.copy(to: $0) }, settings: settings, to: zip)

    try put(to, "gif/a.gif", "A của máy mới")
    let new = Store(to.appendingPathComponent("gitcat.db"))
    let suite = "gifcat-test-\(UUID().uuidString)", box = UserDefaults(suiteName: suite)!
    defer { box.removePersistentDomain(forName: suite) }
    box.set(["a": "😎"], forKey: "emojiByName")
    let r = try Backup.restore(zip, root: to) { new.merge(from: $0); Backup.apply($1, to: box) }
    check(read(to, "gif/a.gif") == "A của máy mới" && read(to, "gif/b mèo.gif") == "B" && read(to, "mp4/a.mp4") == "V" && read(to, "img/a.png") == "P" && r.skipped == 1, "khôi phục thêm phần thiếu, không ghi đè")
    check(read(to, "gif/x.tmp.gif") == nil && read(to, "gif/link.gif") == nil && read(to, "linh-tinh.txt") == nil, "không mang theo file dở, link và file lạ")
    check(new.isPushed("a", pack: "G") && new.members("Mèo") == ["a"], "khôi phục dấu đã đẩy và loại")
    check(box.string(forKey: "emoji") == "🔥" && box.dictionary(forKey: "emojiByName") as? [String: String] == ["a": "😎", "c": "👍"] && box.object(forKey: "laLung") == nil, "cài đặt gộp thêm, bỏ mục lạ")
    let moved = Vault(root: to, rounds: 1000)
    try moved.open(password: "mat khau 1")
    check(try r.vaultAdded && moved.data(moved.entries[0], moved.entries[0].main!) == Data("bí mật".utf8), "khu ẩn sang máy mới vẫn mở bằng mật khẩu cũ")
    let twice = try Backup.restore(zip, root: to) { _, _ in }
    check(twice.vaultSkipped && twice.added == 0, "đang có khu ẩn thì không đụng tới")
    // Bản sao lưu làm trước khi ẩn vẫn còn bản thường của "a"
    let safe = base.appendingPathComponent("da-an"), kept = Store(base.appendingPathComponent("an.db"))
    try put(safe, "gif/a.gif", "A")
    try put(safe, "mp4/a.mp4", "V")
    let hiding = Vault(root: safe, rounds: 1000)
    _ = try hiding.create(password: "mat khau 2")
    try hiding.hide("a", encrypt: true)
    var emoji: [String: String]?
    let third = try Backup.restore(zip, root: safe, hidden: Set(hiding.entries.map(\.name))) { kept.merge(from: $0); emoji = $1["emojiByName"] as? [String: String] }
    check(["gif/a.gif", "mp4/a.mp4", "img/a.png"].allSatisfy { read(safe, $0) == nil } && read(safe, "gif/b mèo.gif") == "B" && third.hidden == 3,
          "khôi phục không đưa ảnh đã ẩn về lại")
    check(!kept.isPushed("a", pack: "G") && kept.members("Mèo").isEmpty && emoji == ["c": "👍"], "sổ và emoji không nhắc lại tên đã ẩn")
    try put(safe, "gif/a.gif", "ảnh khác trùng tên")
    let open = Store(base.appendingPathComponent("mo.db"))
    _ = try Backup.restore(zip, root: safe, hidden: ["a"]) { book, _ in open.merge(from: book) }
    check(open.isPushed("a", pack: "G") && read(safe, "mp4/a.mp4") == nil, "file đang có trùng tên với mục ẩn thì giữ dấu của nó")

    try put(base, "la.zip", "không phải zip")
    var refused = false
    do { _ = try Backup.restore(base.appendingPathComponent("la.zip"), root: to) { _, _ in } } catch { refused = true }
    check(refused, "file lạ thì từ chối")
}

exit(failures == 0 ? 0 : 1)
