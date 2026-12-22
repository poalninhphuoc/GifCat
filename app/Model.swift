import SwiftUI
import AppKit
import CryptoKit
import ImageIO

// Nơi lưu dữ liệu: ~/Pictures/GifCat. Ai đã có sẵn dữ liệu cạnh app hoặc ở ~/gitCat thì dùng tiếp chỗ đó.
let workDir: URL = {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    let old = [Bundle.main.bundleURL.deletingLastPathComponent(), home.appendingPathComponent("gitCat")]
    let found = old.first { fm.fileExists(atPath: $0.appendingPathComponent("gitcat.db").path) }
    let url = found ?? home.appendingPathComponent("Pictures/GifCat")
    // Phải có thư mục trước khi mở gitcat.db
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()

func dir(_ name: String) -> URL { workDir.appendingPathComponent(name) }

func files(_ folder: String, _ ext: String) -> [URL] {
    let all = (try? FileManager.default.contentsOfDirectory(at: dir(folder), includingPropertiesForKeys: nil)) ?? []
    return all.filter { $0.pathExtension.lowercased() == ext }
}

extension URL {
    var baseName: String { deletingPathExtension().lastPathComponent }
}

func byteText(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

/// Một file GIF hoặc video gốc.
struct Item: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int
    let date: Date
    let ratio: CGFloat
    var id: URL { url }
    var name: String { url.baseName }
    var isVideo: Bool { url.pathExtension.lowercased() == "mp4" }

    init(_ url: URL, ratio: CGFloat = 1) {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let v = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        self.url = url
        self.size = v?.fileSize ?? 0
        self.date = v?.contentModificationDate ?? .distantPast
        self.ratio = ratio
    }
}

enum Section: Hashable {
    case all, noSticker, hasSticker, pushed, similar
    case videos, videosDone, videosNew, videosDup
    case packs, vault, storage, settings
    case category(String)

    var title: String {
        switch self {
        case .all: String(localized: "Tất cả")
        case .noSticker: String(localized: "Chưa làm sticker")
        case .hasSticker: String(localized: "Đã có sticker")
        case .pushed: String(localized: "Đã đẩy Telegram")
        case .similar: String(localized: "Nghi trùng")
        case .videos: String(localized: "Tất cả video")
        case .videosDone: String(localized: "Xoá được (đã có GIF)")
        case .videosNew: String(localized: "Chưa chuyển GIF")
        case .videosDup: String(localized: "Trùng nhau")
        case .packs: String(localized: "Gói sticker")
        case .vault: String(localized: "Khu ẩn")
        case .storage: String(localized: "Dung lượng & sao lưu")
        case .settings: String(localized: "Cài đặt")
        case .category(let name): name
        }
    }
    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .noSticker: "circle.dashed"
        case .hasSticker: "face.smiling"
        case .pushed: "paperplane"
        case .similar: "rectangle.on.rectangle"
        case .videos: "film.stack"
        case .videosDone: "trash"
        case .videosNew: "sparkles"
        case .videosDup: "square.on.square"
        case .packs: "shippingbox"
        case .vault: "lock"
        case .storage: "internaldrive"
        case .settings: "gearshape"
        case .category: "tag"
        }
    }
    static let numbered: [Section] = [.all, .noSticker, .hasSticker, .pushed, .videos, .videosDone, .videosNew, .videosDup, .similar]
    /// Màn riêng, không phải danh sách file.
    var isPage: Bool { [.packs, .vault, .storage, .settings].contains(self) }
    var isVideo: Bool { [.videos, .videosDone, .videosNew, .videosDup].contains(self) }
}

enum SortOrder: String, CaseIterable { case newest = "Mới nhất", oldest = "Cũ nhất", largest = "Nặng nhất", name = "Theo tên" }
enum KindFilter: String, CaseIterable { case all = "Tất cả", video = "Từ video", gif = "Từ GIF", other = "Khác" }
enum DateFilter: String, CaseIterable { case all = "Mọi lúc", today = "Hôm nay", week = "7 ngày", month = "30 ngày" }

enum Stage: Int, CaseIterable {
    case download, gif, sticker, push
    var title: String { [String(localized: "Tải video"), String(localized: "Chuyển GIF"), String(localized: "Tạo sticker"), String(localized: "Đẩy Telegram")][rawValue] }
}

struct Progress4 {
    var planned: Set<Stage> = []
    var done: Set<Stage> = []
    var current: Stage?
    var count = ""
    var failed = false
}

/// Một mốc trên dòng thời gian. Không có tiêu đề khi xếp theo dung lượng / tên.
struct TimeGroup: Identifiable {
    let id: String
    var items: [Item]
}

/// Hôm nay, hôm qua, từng ngày trong tuần; cũ hơn thì gom theo tháng.
func timeTitle(_ date: Date, now: Date = .now) -> String {
    let cal = Calendar.current
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
    let vi = Locale(identifier: String(localized: "vi_VN"))
    if days <= 0 { return String(localized: "Hôm nay") }
    if days == 1 { return String(localized: "Hôm qua") }
    if days < 7 { return date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(vi)) }
    let c = cal.dateComponents([.month, .year], from: date)
    return String(localized: "Tháng \(String(c.month ?? 0))/\(String(c.year ?? 0))")
}

/// Các nhóm video giống hệt nhau (chỉ băm những file cùng dung lượng), kèm bảng mã băm để dùng lại.
func sameContent(_ items: [Item], cache: [String: String]) -> ([[Item]], [String: String]) {
    var hashes = cache
    var out: [[Item]] = []
    for (_, same) in Dictionary(grouping: items, by: \.size) where same.count > 1 {
        let byHash = Dictionary(grouping: same) { item -> String in
            let key = "\(item.url.path)|\(item.size)|\(item.date.timeIntervalSince1970)"
            if let h = hashes[key] { return h }
            guard let data = try? Data(contentsOf: item.url, options: .mappedIfSafe) else { return item.url.path }
            let h = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            hashes[key] = h
            return h
        }
        out += byHash.values.filter { $0.count > 1 }
    }
    return (out, hashes)
}

/// Các nhóm GIF nhìn giống nhau, kèm bảng vân tay để dùng lại.
func lookAlike(_ items: [Item], cache: [String: [Similar.Frame]]) -> ([[Item]], [String: [Similar.Frame]]) {
    var prints: [String: [Similar.Frame]] = [:] // chỉ giữ vân tay của các file còn đó
    let all = items.map { item -> [Similar.Frame] in
        let key = "\(item.url.path)|\(item.size)|\(item.date.timeIntervalSince1970)"
        let p = cache[key] ?? Similar.fingerprint(item.url)
        prints[key] = p
        return p
    }
    return (Similar.groups(all, names: items.map(\.name)).map { $0.map { items[$0] } }, prints)
}

/// Những gì đang có trên ổ đĩa, đọc một lượt (chạy được ở luồng nền).
struct LibraryScan: Sendable {
    var gifs: [Item] = []
    var videos: [Item] = []
    var stickers: Set<String> = []
    var ratios: [String: CGFloat]

    init(ratios known: [String: CGFloat]) {
        ratios = known
        for url in files("gif", "gif") where !url.lastPathComponent.hasSuffix(".tmp.gif") {
            let r = ratios[url.path] ?? Self.ratio(url)
            if let r { ratios[url.path] = r }
            gifs.append(Item(url, ratio: r ?? 1))
        }
        videos = files("mp4", "mp4").map { Item($0) }
        stickers = Set(files("sticker", "webm").map(\.baseName))
    }

    private static func ratio(_ url: URL) -> CGFloat? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = p[kCGImagePropertyPixelHeight] as? CGFloat, h > 0 else { return nil }
        return w / h
    }
}

/// Yêu cầu xoá đang chờ người dùng xác nhận.
struct Deletion: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let urls: [URL]
}

@MainActor
final class Model: ObservableObject {
    @Published var gifs: [Item] = [] { didSet { memo = Memo() } }
    @Published var videos: [Item] = [] { didSet { memo = Memo() } }
    @Published var duplicates: [[Item]] = [] { didSet { memo = Memo() } }
    /// Các nhóm GIF nhìn giống nhau; đứng đầu mỗi nhóm là bản nên giữ.
    @Published var similar: [[Item]] = [] { didSet { memo = Memo() } }
    @Published var stickers: Set<String> = [] { didSet { memo = Memo() } }
    @Published var pushed: Set<String> = [] { didSet { memo = Memo() } }
    @Published var known: Set<String> = []
    /// Loại do người dùng đặt, và tên các ảnh trong từng loại.
    @Published var categories: [String] = []
    @Published var members: [String: Set<String>] = [:] { didSet { memo = Memo() } }
    @Published var categoryDialog: CategoryDialog?

    @Published var section: Section = .all { didSet {
        memo = Memo()
        guard section != oldValue else { return }
        multi = false
        clearSelection()
        if section != .vault { vault.detail = nil; if vault.state != .open { vault.pending = [] } }
    } }
    /// Chế độ chọn nhiều: bấm ảnh nào tích ảnh đó.
    @Published var multi = false
    @Published var search = "" { didSet { memo = Memo() } }
    @Published var sort: SortOrder = .newest { didSet { memo = Memo() } }
    @Published var kind: KindFilter = .all { didSet { memo = Memo() } }
    @Published var period: DateFilter = .all { didSet { memo = Memo() } }

    /// Kết quả lọc và số đếm, tính một lần rồi dùng lại đến khi dữ liệu, bộ lọc hoặc ngày thay đổi.
    private struct Memo {
        var visible: [Item]?
        var groups: [TimeGroup]?
        var counts: [Section: Int] = [:]
        var gifNames: Set<String>?
        var recent: [Item]?
        let day = Calendar.current.startOfDay(for: .now)
    }
    private var memo = Memo()

    /// 6 GIF mới nhất, cho khung thả nhanh.
    var recent: [Item] {
        if let r = memo.recent { return r }
        let r = Array(gifs.sorted { $0.date > $1.date }.prefix(6))
        memo.recent = r
        return r
    }
    private func freshDay() { if !Calendar.current.isDateInToday(memo.day) { memo = Memo() } }

    /// Cửa sổ chính: phím tắt chỉ ăn ở đây, không ăn ở khung tai thỏ hay menu bar.
    weak var window: NSWindow?
    let playback = Playback()
    /// Đóng cửa sổ thì app vẫn chạy nền, nên phải tự dừng video đang xem.
    func stopWatching() {
        playback.player?.pause()
        vault.playback.player?.pause()
        detail = nil
        vault.detail = nil
    }
    var monitor: Any?
    /// Mở lại cửa sổ chính từ tai thỏ / menu bar.
    var openMain: (() -> Void)?
    let vault = VaultSession(root: workDir)
    let jobs = JobList()
    lazy var notch = Notch(self)
    /// Việc chạy từ hàng đợi: xong thì không nhảy màn.
    var quiet = false

    @Published var picked: Set<URL> = []
    private var anchor: URL?
    /// Ảnh đang đứng khi di chuyển bằng mũi tên.
    @Published var cursor: URL?
    var columns = 1
    @Published var showHelp = false
    @Published var deck: Deck?
    let motion = SwipeMotion()
    @Published var swipeAll = false
    @Published var queue: [String] = []
    var pumping = false
    var flying = false
    @Published var focusRequest: FocusTarget?
    @Published var detail: Item? { didSet { if detail == nil { playback.player?.pause() } } }
    /// Màn xem lớn phóng ra từ đây: chỗ vừa bấm, tính theo khung của màn đó.
    var zoomPoint = UnitPoint.center
    /// Hướng vừa chuyển trong màn xem lớn: 1 là tới, -1 là lui.
    var stepSide = 1

    static func point(of event: NSEvent?, in window: NSWindow?) -> UnitPoint {
        guard let event, let window, event.window === window else { return .center }
        let area = window.contentLayoutRect, at = event.locationInWindow
        let w = min(980, area.width), h = min(660, area.height)
        guard w > 0, h > 0 else { return .center }
        return UnitPoint(x: (at.x - area.midX) / w + 0.5, y: (area.midY - at.y) / h + 0.5)
    }
    @Published var deletion: Deletion?
    /// Video đang mở bảng cắt đoạn; `trimPush` là cắt xong thì đẩy luôn.
    @Published var trim: Item?
    private var trimPush = false

    @Published var busy = false
    @Published var status = String(localized: "Dán link, dán ảnh hoặc kéo ảnh/video vào cửa sổ.")
    @Published var progress = Progress4()
    /// Có giá trị khi việc đang chạy huỷ được; nút Huỷ chỉ hiện lúc đó.
    @Published var stop: (() -> Void)?
    private var cancelled = false

    @Published var link = ""
    @Published var choices: [XDownload.Media] = []
    @Published var token = ""
    private var savedToken: String?
    @Published var packURL: URL?
    @Published var emojiByName = UserDefaults.standard.dictionary(forKey: "emojiByName") as? [String: String] ?? [:]

    // Phải đọc trước khi Store tạo gitcat.db
    private let firstRun = !FileManager.default.fileExists(atPath: dir("gitcat.db").path)
    let store = Store(dir("gitcat.db"))
    private var hashes: [String: String] = [:]
    private var ratios: [String: CGFloat] = [:]
    private var loads = 0
    /// Vân tay GIF, ghi ra file để lần mở sau khỏi tính lại.
    private var prints = (try? JSONDecoder().decode([String: [Similar.Frame]].self, from: Data(contentsOf: dir("similar.json")))) ?? [:]
    private var similarTask: Task<Void, Never>?
    private var similarScan = 0
    private var held = 0
    private var scan = 0

    init() {
        for d in ["mp4", "gif", "sticker"] {
            try? FileManager.default.createDirectory(at: dir(d), withIntermediateDirectories: true)
        }
        if firstRun { addSamples() }
        // Đã đẩy sticker vào gói tên cũ (GitCat) mà chưa đặt tên riêng thì dùng tiếp gói đó
        if UserDefaults.standard.object(forKey: "packTitle") == nil && store.hasPack("GitCat") {
            UserDefaults.standard.set("GitCat", forKey: "packTitle")
        }
        // Chỉ chụp lại một lần: những gói đã đẩy lúc này được tạo bằng cách đặt địa chỉ cũ
        if UserDefaults.standard.object(forKey: "legacyPacks") == nil { legacyPacks = Set(store.packTitles()) }
        reload()
        AppDelegate.model = self
        // Đợi app khởi động xong rồi mới dựng khung tai thỏ và chạy tiếp hàng đợi còn dở
        DispatchQueue.main.async { self.notch.update(); self.pumpJobs() }
    }

    /// Lần mở đầu tiên: chép vài GIF mẫu để thư viện không trống.
    private func addSamples() {
        guard files("gif", "gif").isEmpty else { return }
        for u in Bundle.main.urls(forResourcesWithExtension: "gif", subdirectory: "samples") ?? [] {
            try? FileManager.default.copyItem(at: u, to: dir("gif").appendingPathComponent(u.lastPathComponent))
        }
    }

    // MARK: Đọc thư mục

    /// Đọc lại ngay, dùng khi vừa thêm / xoá file.
    func reload() { apply(LibraryScan(ratios: ratios)) }

    /// Đọc lại ở luồng nền, dùng khi quay lại app.
    func refresh() {
        let current = loads, known = ratios
        Task {
            let scan = await Task.detached(priority: .userInitiated) { LibraryScan(ratios: known) }.value
            if current == loads { apply(scan) } // đã có lượt đọc mới hơn thì bỏ
        }
    }

    /// Chỉ gán phần thật sự đổi, để cửa sổ không phải vẽ lại vô ích.
    private func apply(_ scan: LibraryScan) {
        loads += 1
        ratios = scan.ratios
        let newVideos = scan.videos != videos
        var newRank = scan.gifs != gifs
        if newRank { gifs = scan.gifs }
        if newVideos { videos = scan.videos }
        let saved = store.gifNames()
        for g in gifs where !saved.contains(g.name) { store.addGif(g.name) }
        let names = saved.union(gifs.map(\.name)).union(videos.map(\.name))
        if names != known { known = names }
        let sent = store.pushedNames()
        if sent != pushed { pushed = sent; newRank = true }
        if scan.stickers != stickers { stickers = scan.stickers; newRank = true }
        reloadCategories()
        if newVideos { refreshDuplicates() }
        if newRank { refreshSimilar() }
        let alive = Set((gifs + videos).map(\.url))
        if !picked.isSubset(of: alive) { picked.formIntersection(alive) }
        if let d = detail {
            let now = (d.isVideo ? videos : gifs).first { $0.url == d.url }
            if now != d { detail = now }
        }
    }

    /// Dò video trùng ở luồng nền, vì phải đọc nội dung file.
    private func refreshDuplicates() {
        // Bỏ ngay các file đã mất, khỏi đợi dò xong
        let alive = Set(videos.map(\.url))
        duplicates = duplicates.map { $0.filter { alive.contains($0.url) } }.filter { $0.count > 1 }
        scan += 1
        let current = scan, items = videos, cache = hashes
        Task.detached(priority: .utility) {
            let (groups, found) = sameContent(items, cache: cache)
            await MainActor.run {
                self.hashes.merge(found) { _, new in new }
                guard current == self.scan else { return } // đã có lượt đọc mới hơn
                // Đứng đầu mỗi nhóm là bản nên giữ: đã có GIF, rồi đến bản cũ nhất
                self.duplicates = groups.map { group in
                    group.sorted { a, b in
                        let ga = self.hasGif(a.name), gb = self.hasGif(b.name)
                        return ga == gb ? a.date < b.date : ga
                    }
                }
            }
        }
    }

    /// So hình các GIF ở luồng nền; vân tay đã tính thì dùng lại.
    @discardableResult
    private func refreshSimilar() -> Task<Void, Never> {
        let alive = Set(gifs.map(\.url))
        similar = similar.map { $0.filter { alive.contains($0.url) } }.filter { $0.count > 1 }
        similarScan += 1
        let current = similarScan, previous = similarTask
        let task = Task {
            await previous?.value // không quét chồng nhau, lượt sau dùng được vân tay lượt trước
            guard current == similarScan else { return } // đã có lượt đọc mới hơn
            let items = gifs.sorted { $0.date < $1.date }, cache = prints
            let (groups, found) = await Task.detached(priority: .utility) {
                let (groups, found) = lookAlike(items, cache: cache)
                if Set(found.keys) != Set(cache.keys) { try? JSONEncoder().encode(found).write(to: dir("similar.json"), options: .atomic) }
                return (groups, found)
            }.value
            prints = found
            guard current == similarScan else { return }
            // Nên giữ: đã đẩy Telegram, rồi đã có sticker, rồi bản cũ nhất
            similar = groups.map { group in
                let rank = { (i: Item) in self.pushed.contains(i.name) ? 0 : self.stickers.contains(i.name) ? 1 : 2 }
                return group.sorted { rank($0) == rank($1) ? $0.date < $1.date : rank($0) < rank($1) }
            }
        }
        similarTask = task
        return task
    }

    /// Trong các GIF vừa làm, cái nào nhìn giống một ảnh đã có (hoặc giống nhau thì giữ lại cái đầu).
    private func suspects(_ names: Set<String>) async -> Set<String> {
        // Có lượt đọc mới chen vào thì đợi lượt đó
        var seen = 0
        repeat { let task = refreshSimilar(); seen = similarScan; await task.value } while seen != similarScan
        var out: Set<String> = []
        for group in similar {
            let new = group.filter { names.contains($0.name) }
            out.formUnion((new.count == group.count ? Array(new.dropFirst()) : new).map(\.name))
        }
        return out
    }

    /// Chọn mọi bản trừ bản đầu mỗi nhóm, để người dùng xem lại rồi mới xoá.
    func selectExtras() {
        multi = true
        picked = Set(similar.flatMap { $0.dropFirst() }.map(\.url))
    }

    private var gifNames: Set<String> {
        if let n = memo.gifNames { return n }
        let n = Set(gifs.map(\.name))
        memo.gifNames = n
        return n
    }
    func hasGif(_ name: String) -> Bool { gifNames.contains(name) }
    var waiting: Int { count(in: .videosNew) }

    // MARK: Lọc

    func count(in s: Section) -> Int {
        if let n = memo.counts[s] { return n }
        let n = items(in: s).count
        memo.counts[s] = n
        return n
    }

    func items(in s: Section) -> [Item] {
        let done = gifNames
        switch s {
        case .all: return gifs
        case .noSticker: return gifs.filter { !stickers.contains($0.name) }
        case .hasSticker: return gifs.filter { stickers.contains($0.name) }
        case .pushed: return gifs.filter { pushed.contains($0.name) }
        case .similar: return similar.flatMap { $0 }
        case .videos: return videos
        case .videosDone: return videos.filter { done.contains($0.name) }
        case .videosNew: return videos.filter { !done.contains($0.name) }
        case .videosDup: return duplicates.flatMap { $0 }
        case .packs, .vault, .storage, .settings: return []
        case .category(let c): return gifs.filter { members[c]?.contains($0.name) == true }
        }
    }

    var visible: [Item] {
        freshDay()
        if let v = memo.visible { return v }
        let v = filtered()
        memo.visible = v
        return v
    }

    private func filtered() -> [Item] {
        var list = items(in: section)
        if !search.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(search) } }
        switch kind {
        case .all: break
        case .video: list = list.filter { $0.name.contains("-video-") }
        case .gif: list = list.filter { $0.name.contains("-gif-") }
        case .other: list = list.filter { !$0.name.contains("-video-") && !$0.name.contains("-gif-") }
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let since: Date? = switch period {
        case .all: nil
        case .today: today
        case .week: calendar.date(byAdding: .day, value: -6, to: today)
        case .month: calendar.date(byAdding: .day, value: -29, to: today)
        }
        if let since { list = list.filter { $0.date >= since } }
        // Màn Trùng nhau giữ nguyên thứ tự theo nhóm
        if section == .videosDup || section == .similar { return list }
        return list.sorted { a, b in
            switch sort {
            case .newest: a.date > b.date
            case .oldest: a.date < b.date
            case .largest: a.size > b.size
            case .name: a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// `visible` cắt thành các mốc thời gian (danh sách đã xếp theo ngày nên chỉ cần gom các mục liền nhau).
    var groups: [TimeGroup] {
        freshDay()
        if let g = memo.groups { return g }
        let g = grouped()
        memo.groups = g
        return g
    }

    private func grouped() -> [TimeGroup] {
        let list = visible
        if section == .similar || section == .videosDup {
            return (section == .similar ? similar : duplicates).enumerated().compactMap { n, group in
                let urls = Set(group.map(\.url))
                let items = list.filter { urls.contains($0.url) }
                return items.isEmpty ? nil : TimeGroup(id: String(localized: "Nhóm \(n + 1)"), items: items)
            }
        }
        guard sort == .newest || sort == .oldest else { return [TimeGroup(id: "", items: list)] }
        var out: [TimeGroup] = []
        for item in list {
            let title = timeTitle(item.date)
            if out.last?.id == title { out[out.count - 1].items.append(item) }
            else { out.append(TimeGroup(id: title, items: [item])) }
        }
        return out
    }

    /// Tích cả mốc; đã tích đủ rồi thì bỏ tích.
    func toggleGroup(_ group: TimeGroup) {
        let urls = Set(group.items.map(\.url))
        if urls.isSubset(of: picked) { picked.subtract(urls) } else { picked.formUnion(urls); multi = true }
    }

    /// Ảnh ngay trên / dưới, tính theo hàng của từng mốc.
    private func vertical(from url: URL, down: Bool) -> URL? {
        let width = max(1, columns)
        let rows = groups.flatMap { g in
            stride(from: 0, to: g.items.count, by: width).map { g.items[$0..<min($0 + width, g.items.count)].map(\.url) }
        }
        guard let r = rows.firstIndex(where: { $0.contains(url) }), let c = rows[r].firstIndex(of: url) else { return nil }
        let next = r + (down ? 1 : -1)
        guard rows.indices.contains(next) else { return nil }
        return rows[next][min(c, rows[next].count - 1)]
    }

    // MARK: Chọn

    /// Bấm ảnh / video: xem lớn. Đang chọn nhiều (hoặc giữ ⌘): tích / bỏ tích. Shift: cả dải.
    func click(_ url: URL, _ flags: NSEvent.ModifierFlags) {
        endTyping()
        if !multi && flags.intersection([.command, .shift]).isEmpty {
            picked = [url]; anchor = url; cursor = url
            zoomPoint = Self.point(of: NSApp.currentEvent, in: window)
            detail = visible.first { $0.url == url }
            return
        }
        // ⌘ / ⇧ bấm cũng là vào chế độ chọn
        if !multi { multi = true; clearSelection() }
        let order = visible.map(\.url)
        if flags.contains(.shift), let a = anchor, let i = order.firstIndex(of: a), let j = order.firstIndex(of: url) {
            let range = Set(order[min(i, j)...max(i, j)])
            picked.formUnion(range)
            cursor = url
            return
        }
        picked.formSymmetricDifference([url])
        anchor = url
        cursor = url
    }

    /// Mũi tên: đi sang ảnh khác; giữ Shift thì chọn cả dải từ điểm đầu.
    func move(_ step: Int, vertically: Bool = false, extend: Bool) {
        let order = visible.map(\.url)
        guard !order.isEmpty else { return }
        guard let c = cursor, picked.contains(c), let i = order.firstIndex(of: c) else {
            picked = [order[0]]; anchor = order[0]; cursor = order[0]
            return
        }
        let j: Int
        if vertically {
            guard let url = vertical(from: c, down: step > 0), let k = order.firstIndex(of: url) else { return }
            j = k
        } else {
            j = i + step
        }
        guard order.indices.contains(j) else { return }
        if extend, let a = anchor, let k = order.firstIndex(of: a) { picked = Set(order[min(j, k)...max(j, k)]) }
        else { picked = [order[j]]; anchor = order[j] }
        cursor = order[j]
    }

    /// Còn ảnh để lùi / tới khi đang xem lớn không.
    func canStep(_ step: Int) -> Bool {
        let list = visible
        guard let d = detail, let i = list.firstIndex(where: { $0.url == d.url }) else { return false }
        return list.indices.contains(i + step)
    }

    /// Đang xem lớn thì ← → chuyển ảnh.
    func stepDetail(_ step: Int) {
        let list = visible
        guard let d = detail, let i = list.firstIndex(where: { $0.url == d.url }), list.indices.contains(i + step) else { return }
        let next = list[i + step]
        // Đã sang mục khác thì lúc đóng không thu về thẻ cũ nữa
        zoomPoint = .center
        stepSide = step
        detail = next
        if picked.count <= 1 { picked = [next.url] }
        anchor = next.url; cursor = next.url
    }

    /// Ảnh mà lệnh trên menu tác động: ảnh đang xem lớn, không thì các ảnh đã chọn.
    var targets: [Item] { detail.map { [$0] } ?? selection }

    private var blocked: Bool { !vault.pending.isEmpty && vault.state == .open || deletion != nil || !choices.isEmpty || showHelp || trim != nil || categoryDialog != nil }

    func go(_ s: Section) {
        guard !blocked else { return }
        detail = nil
        deck = nil
        section = s
    }

    func focusField(_ target: FocusTarget) {
        guard !blocked else { return }
        detail = nil
        deck = nil
        if section.isPage { section = .all }
        DispatchQueue.main.async { self.focusRequest = target }
    }

    func openSelected() {
        guard !blocked, let first = selection.first else { return }
        zoomPoint = .center
        detail = first
    }

    func deleteTargets() {
        guard !blocked else { return }
        targets.first?.isVideo == true ? askDeleteVideos(targets) : askDeleteGifs(targets)
    }

    func selectAll() { picked = Set(visible.map(\.url)); multi = true }
    func toggleMulti() {
        multi.toggle()
        clearSelection() // vào hay thoát đều bắt đầu từ chưa tích gì
    }
    func clearSelection() { picked = []; anchor = nil }

    /// Các mục đang chọn VÀ đang hiện, để không xoá/đẩy nhầm thứ bị bộ lọc che.
    var selection: [Item] { visible.filter { picked.contains($0.url) } }

    /// Ở các màn video: chọn những bản xoá được an toàn.
    func selectDeletable() {
        multi = true
        if section == .videosDup {
            picked = Set(duplicates.flatMap { $0.dropFirst() }.map(\.url))
        } else {
            picked = Set(visible.filter { hasGif($0.name) }.map(\.url))
        }
    }

    // MARK: Xoá (vào Thùng rác, sổ giữ nguyên)

    func askDeleteGifs(_ items: [Item]) {
        guard !busy, !items.isEmpty else { return }
        let urls = items.flatMap { [$0.url, dir("sticker/\($0.name).webm"), dir("mp4/\($0.name).mp4")] }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        deletion = Deletion(
            title: String(localized: "Xoá \(items.count) GIF đã chọn?"),
            message: String(localized: "GIF, sticker và video gốc của chúng sẽ vào Thùng rác. Sticker đã đẩy trên Telegram vẫn còn."),
            urls: urls)
    }

    func askDeleteVideos(_ items: [Item]) {
        guard !busy, !items.isEmpty else { return }
        let lost = items.filter { !hasGif($0.name) }.count
        var message = String(localized: "Giải phóng \(byteText(items.reduce(0) { $0 + $1.size })). GIF và sticker vẫn giữ.")
        if lost > 0 { message += String(localized: " Lưu ý: \(lost) video chưa có GIF.") }
        deletion = Deletion(title: String(localized: "Xoá \(items.count) video gốc?"), message: message, urls: items.map(\.url))
    }

    func perform(_ d: Deletion) {
        var failed = 0
        for u in d.urls {
            do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch { failed += 1 }
        }
        deletion = nil
        detail = nil
        clearSelection()
        reload()
        status = failed == 0 ? String(localized: "Đã chuyển \(d.urls.count) file vào Thùng rác.") : String(localized: "Có lỗi: không xoá được \(failed) file.")
    }

    // MARK: Tiến độ

    private func start(_ stage: Stage, plan: Set<Stage>? = nil) {
        if let plan { progress = Progress4(planned: plan) }
        progress.planned.insert(stage)
        if let c = progress.current, c != stage { progress.done.insert(c) }
        progress.current = stage
        progress.count = ""
        progress.failed = false
    }

    private func finishProgress() {
        if let c = progress.current { progress.done.insert(c) }
        progress.current = nil
        progress.count = ""
    }

    private func fail(_ message: String) {
        busy = false
        progress.failed = true
        status = String(localized: "Có lỗi: \(message)")
        reload()
    }

    // MARK: Xử lý

    func add(_ urls: [URL]) {
        // Kéo ảnh từ trình duyệt vào thì ra link web: lấy như khi dán link
        if let web = urls.first, urls.allSatisfy({ !$0.isFileURL && $0.scheme == "https" }) {
            if busy { enqueueLinks(urls.map(\.absoluteString)) }
            else { detail = nil; link = web.absoluteString; download(); enqueueRest(urls.dropFirst()) }
            return
        }
        // File giải mã tạm của khu ẩn mà thả lại vào đây thì thành lộ, bỏ qua
        let files = urls.filter { $0.isFileURL && !$0.standardizedFileURL.path.contains("/gifcat-vault/") }
        var n = 0
        // Kéo GIF của chính app rồi thả lại vào cửa sổ thì bỏ qua, không báo gì
        let clips = files.filter { videoExts.contains($0.pathExtension.lowercased()) && !["mp4", "sticker"].map({ dir($0).path + "/" }).contains(where: $0.path.hasPrefix) }
        let mp4 = clips.filter { $0.pathExtension.lowercased() == "mp4" }
        let other = clips.filter { $0.pathExtension.lowercased() != "mp4" }
        let images = files.filter { ImageImport.isImage($0) && !$0.path.hasPrefix(dir("gif").path + "/") }
        if busy, !(other + images).isEmpty {
            enqueueLinks((other + images + mp4).map(\.absoluteString))
            return
        }
        if !other.isEmpty { importClips(other, then: mp4 + images); return }
        guard !mp4.isEmpty || !images.isEmpty else { return }
        for u in mp4 {
            let to = dir("mp4").appendingPathComponent(u.lastPathComponent)
            if !FileManager.default.fileExists(atPath: to.path),
               (try? FileManager.default.copyItem(at: u, to: to)) != nil { n += 1 }
        }
        if !images.isEmpty {
            if n > 0 { reload() }
            importImages(files: images, pasted: [])
            return
        }
        status = n > 0 ? String(localized: "Đã thêm \(n) video. Bấm Chuyển GIF để làm tiếp.") : String(localized: "Không có video mp4 mới.")
        reload()
    }

    /// Đổi mov / m4v / webm sang mp4 rồi mới cất, để các bước sau chỉ phải lo một loại.
    private func importClips(_ clips: [URL], then rest: [URL]) {
        guard !busy else { return }
        busy = true
        progress = Progress4()
        Task {
            var done = 0, error: String?
            for (i, clip) in clips.enumerated() {
                status = String(localized: "Đang đổi video sang mp4 \(i + 1)/\(clips.count)…")
                do {
                    try await Task.detached { try ImageImport.toMP4(clip, into: dir("mp4")) }.value
                    done += 1
                } catch let e { error = e.localizedDescription }
            }
            busy = false
            reload()
            progress.failed = error != nil
            status = error.map { String(localized: "Có lỗi: \($0)") } ?? String(localized: "Đã thêm \(done) video. Bấm Chuyển GIF để làm tiếp.")
            if !rest.isEmpty { add(rest) }
        }
    }

    /// Xoá nền ảnh gốc của các GIF làm từ ảnh tĩnh (cái khác bỏ qua), rồi làm lại GIF. Sticker cũ (còn nền) vào Thùng rác.
    func removeBackground(_ items: [Item]) {
        let todo = items.filter { ImageImport.canCutout($0.name) }
        guard !busy else { return }
        guard !todo.isEmpty else { status = String(localized: "Chỉ xoá nền được ảnh tĩnh đã thêm vào, GIF/video chuyển động thì không."); return }
        busy = true
        status = String(localized: "Đang xoá nền…")
        Task {
            var done = 0, miss = 0, error: String?
            for (i, item) in todo.enumerated() {
                status = String(localized: "Đang xoá nền \(i + 1)/\(todo.count)…")
                do {
                    if try await ImageImport.recut(item.name) {
                        done += 1
                        GifCache.forget(item.url)
                        let old = dir("sticker/\(item.name).webm")
                        if FileManager.default.fileExists(atPath: old.path) { try? FileManager.default.trashItem(at: old, resultingItemURL: nil) }
                    } else { miss += 1 }
                } catch let e { error = e.localizedDescription }
            }
            busy = false
            reload()
            if let error { status = String(localized: "Có lỗi: \(error)"); return }
            status = String(localized: "Đã xoá nền \(done) ảnh. Bấm Tạo sticker để làm lại sticker.")
            if miss > 0 { status += String(localized: " \(miss) ảnh không tách được nền.") }
            if done == 0 { status = String(localized: "Không tách được nền ảnh này (ảnh đã trong suốt hoặc không thấy vật thể).") }
        }
    }

    /// Ảnh dán từ clipboard.
    func paste(_ images: [NSImage]) {
        guard !images.isEmpty else { return }
        detail = nil
        importImages(files: [], pasted: images)
    }

    /// Đổi ảnh (file kéo vào hoặc ảnh dán) thành GIF rồi đi tiếp như video vừa tải.
    private func importImages(files: [URL], pasted: [NSImage]) {
        guard !busy else { status = String(localized: "Đang bận, đợi xong rồi dán lại."); return }
        busy = true
        status = String(localized: "Đang đổi ảnh thành GIF…")
        start(.download, plan: autoPush ? Set(Stage.allCases) : [.download, .gif])
        let task = Task {
            var got: [URL] = []
            var failed: String?
            do {
                let gifDir = dir("gif")
                try FileManager.default.createDirectory(at: gifDir, withIntermediateDirectories: true)
                for u in files {
                    let name = u.deletingPathExtension().lastPathComponent
                    if u.pathExtension.lowercased() == "gif" {
                        // GIF có sẵn thì giữ nguyên chuyển động, chỉ chép vào
                        let to = gifDir.appendingPathComponent(ImageImport.freeName(ImageImport.cleanName(name), in: gifDir) + ".gif")
                        do { try FileManager.default.copyItem(at: u, to: to); got.append(to) }
                        catch { failed = error.localizedDescription }
                        continue
                    }
                    do {
                        guard let img = NSImage(contentsOf: u) else { throw AppError(String(localized: "Không đọc được ảnh này.")) }
                        got.append(try await ImageImport.makeGif(img, name: name, into: gifDir))
                    } catch { failed = error.localizedDescription }
                }
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.dateFormat = "yyyyMMdd-HHmmss"
                let stamp = fmt.string(from: Date())
                for img in pasted {
                    do { got.append(try await ImageImport.makeGif(img, name: "anh-dan-\(stamp)", into: gifDir)) }
                    catch { failed = error.localizedDescription }
                }
                try Task.checkCancellation()
            } catch { failed = error.localizedDescription }
            stop = nil
            busy = false
            held = 0
            if got.isEmpty {
                progress = Progress4()
                progress.failed = true
                status = String(localized: "Có lỗi: \(failed ?? "")")
                reload()
                return
            }
            start(.gif)
            reload()
            afterFetch(got, error: failed.map { String(localized: "Có lỗi: \($0)") }, imported: true)
        }
        stop = { task.cancel() }
    }

    private func run(_ script: String, _ args: [String], env: [String: String] = [:], total: Int,
                     failure: (@MainActor () -> Void)? = nil, then: (@MainActor () -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        let label = script == "sticker.sh" ? String(localized: "Đang tạo sticker") : String(localized: "Đang chuyển GIF")
        status = "\(label)…"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        // Script đi kèm trong app, làm việc trong thư mục dữ liệu
        guard let path = Bundle.main.path(forResource: script, ofType: nil) else { fail(String(localized: "Thiếu \(script) trong app, hãy đóng gói lại.")); return }
        p.arguments = [path] + args
        p.currentDirectoryURL = workDir
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        e["GIFCAT_DIR"] = workDir.path
        e["GIFCAT_LANG"] = Bundle.main.preferredLocalizations.first ?? "vi"
        e.merge(env) { _, new in new }
        p.environment = e
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { fail(error.localizedDescription); failure?(); return }
        cancelled = false
        stop = {
            self.cancelled = true
            self.stop = nil
            killTree(p)
        }
        Task.detached {
            var log = ""
            var shown = 0
            do {
                while true {
                    let data = pipe.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    log += String(decoding: data, as: UTF8.self)
                    let done = log.split(separator: "\n").filter { $0.hasPrefix("ok ") }.count
                    // Chỉ đọc lại thư mục khi có thêm file xong
                    guard done > shown else { continue }
                    shown = done
                    await MainActor.run {
                        if total > 0 {
                            self.progress.count = "\(min(done, total))/\(total)"
                            self.status = "\(label) \(min(done, total))/\(total)…"
                        }
                        self.reload()
                    }
                }
                p.waitUntilExit()
            }
            let code = p.terminationStatus
            let failed = code != 0 || log.contains("\nlỗi") || log.hasPrefix("lỗi") || log.contains("\nerror ") || log.hasPrefix("error ")
            // Báo đúng các dòng lỗi; script chết giữa chừng thì lấy dòng cuối
            let lines = log.split(separator: "\n").map(String.init)
            let errors = lines.filter { $0.hasPrefix("lỗi") || $0.hasPrefix("error ") }
            let message = errors.isEmpty ? lines.last ?? "" : errors.joined(separator: " · ")
            await MainActor.run {
                self.stop = nil
                if self.cancelled {
                    // Dọn file dở dang
                    for f in files("gif", "gif") where f.lastPathComponent.hasSuffix(".tmp.gif") { try? FileManager.default.removeItem(at: f) }
                    self.showCancelled()
                    failure?()
                    return
                }
                if failed { self.fail(message); failure?(); return }
                self.busy = false
                self.status = String(localized: "Xong.")
                self.finishProgress()
                self.reload()
                then?()
            }
        }
    }

    private func showCancelled() {
        busy = false
        progress = Progress4()
        status = String(localized: "Đã huỷ.")
        reload()
    }

    private var maxMB: Int { UserDefaults.standard.object(forKey: "maxMB") as? Int ?? 5 }
    private var autoPush: Bool { UserDefaults.standard.bool(forKey: "autoPush") }

    /// Chuyển mọi video chưa có GIF.
    func convert() {
        guard !busy else { return }
        start(.gif, plan: [.gif])
        run("mp42gif.sh", [], env: ["MAXMB": "\(maxMB)"], total: waiting)
    }

    func redo(_ name: String) {
        guard !busy else { return }
        start(.gif, plan: [.gif])
        run("mp42gif.sh", [], env: ["ONLY": name, "MAXMB": "\(maxMB)"], total: 1)
    }

    /// Đọc link: một video thì tải luôn, nhiều video thì mở bảng chọn.
    func download() {
        guard !link.isEmpty else { return }
        if busy { enqueueLinks([link]); link = ""; return }
        busy = true
        status = String(localized: "Đang đọc link…")
        start(.download, plan: autoPush ? Set(Stage.allCases) : [.download, .gif])
        let task = Task {
            do {
                let found = try await XDownload.list(link)
                try Task.checkCancellation()
                stop = nil
                busy = false
                reload()
                if found.count == 1 && known.contains(found[0].name) {
                    link = ""
                    progress = Progress4()
                    status = String(localized: "Video này đã có rồi, bỏ qua.")
                }
                else if found.count == 1 { fetch(found) }
                else {
                    choices = found
                    progress = Progress4()
                    status = String(localized: "Bài có \(found.count) video, chọn cái cần lấy.")
                }
            } catch {
                stop = nil
                Task.isCancelled ? showCancelled() : fail(error.localizedDescription)
            }
        }
        stop = { task.cancel() }
    }

    /// Tải các mục đã chọn rồi chuyển GIF; nếu bật tự đẩy thì làm sticker và gửi lên Telegram luôn.
    func fetch(_ items: [XDownload.Media]) {
        guard !busy, !items.isEmpty else { return }
        choices = []
        busy = true
        start(.download, plan: autoPush ? Set(Stage.allCases) : [.download, .gif])
        let task = Task {
            do {
                var got: [URL] = []
                for item in items {
                    progress.count = "\(got.count + 1)/\(items.count)"
                    status = String(localized: "Đang tải \(got.count + 1)/\(items.count)…")
                    got.append(item.image ? try await saveImage(item) : try await XDownload.save(item, into: dir("mp4")))
                }
                try Task.checkCancellation()
                stop = nil
                busy = false
                held = 0
                link = ""
                start(.gif)
                reload()
                // Chỉ có ảnh thì đã thành GIF rồi, không cần chạy chuyển video
                if items.allSatisfy(\.image) { afterFetch(got); return }
                run("mp42gif.sh", [], env: ["MAXMB": "\(maxMB)"], total: waiting, failure: {
                    // Lỗi ở video khác thì vẫn làm tiếp với các video vừa tải, và giữ lời báo lỗi
                    guard !self.cancelled, got.allSatisfy({ self.hasGif($0.baseName) }) else { return }
                    self.afterFetch(got, error: self.status)
                }, then: { self.afterFetch(got) })
            } catch {
                stop = nil
                Task.isCancelled ? showCancelled() : fail(error.localizedDescription)
            }
        }
        stop = { task.cancel() }
    }

    /// Tải một ảnh từ link rồi đổi thành GIF (đã có thì dùng lại).
    private func saveImage(_ item: XDownload.Media) async throws -> URL {
        let gif = dir("gif/\(item.name).gif")
        if FileManager.default.fileExists(atPath: gif.path) { return gif }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let raw = try await XDownload.save(item, into: tmp)
        guard let img = NSImage(contentsOf: raw) else { throw AppError(String(localized: "Không đọc được ảnh này.")) }
        return try await ImageImport.makeGif(img, name: item.name, into: dir("gif"), unique: false)
    }

    /// Tải và chuyển xong: so với ảnh đã có. Bản nghi trùng thì không tự đẩy.
    private func afterFetch(_ got: [URL], error: String? = nil, imported: Bool = false) {
        let names = Set(got.map(\.baseName))
        busy = true // khoá trong lúc so, khỏi chen việc khác
        status = String(localized: "Đang so với ảnh đã có…")
        Task {
            let same = await suspects(names)
            busy = false
            if autoPush {
                let send = got.filter { !same.contains($0.baseName) }.map { dir("gif/\($0.baseName).gif") }
                if same.isEmpty { makeStickers(send, continuing: true); return }
                if !send.isEmpty {
                    held = same.count
                    makeStickers(send, continuing: true)
                    return
                }
                progress = Progress4()
            }
            if !quiet {
                section = .all
                picked = Set(gifs.filter { names.contains($0.name) }.map(\.url))
            }
            status = imported ? String(localized: "Đã thêm \(got.count) ảnh, chọn rồi bấm Tạo sticker.") : String(localized: "Đã tải và chuyển \(got.count) GIF.")
            if !same.isEmpty {
                status += String(localized: " \(same.count) GIF nghi trùng, xem mục Nghi trùng.")
            }
            if let error { status = error }
        }
    }

    /// Làm một sticker cho hàng đợi quẹt (không tự đẩy, việc đẩy do hàng đợi lo).
    func makeSticker(_ name: String, done: @escaping @MainActor (Bool) -> Void) {
        let mode = UserDefaults.standard.string(forKey: "stickerMode") ?? "speed"
        start(.sticker, plan: [.sticker, .push])
        run("sticker.sh", ["gif/\(name).gif"], env: ["MODE": mode], total: 1,
            failure: { done(false) }, then: { done(true) })
    }

    func makeStickers(_ sources: [URL], thenPush: Bool = false, continuing: Bool = false) {
        guard !busy, !sources.isEmpty else { return }
        if askTrim(sources.map(\.baseName), push: thenPush) { return }
        let push = thenPush || autoPush
        let names = sources.map(\.baseName)
        let mode = UserDefaults.standard.string(forKey: "stickerMode") ?? "speed"
        start(.sticker, plan: continuing ? nil : (push ? [.sticker, .push] : [.sticker]))
        run("sticker.sh", sources.map { "gif/\($0.lastPathComponent)" }, env: ["MODE": mode], total: sources.count, then: {
            if push { self.push(names, continuing: true) }
        })
    }

    /// Đẩy các GIF đã chọn: cái nào chưa có sticker thì làm trước rồi đẩy cả lượt.
    func pushItems(_ items: [Item]) {
        guard !busy, !items.isEmpty else { return }
        guard canPush() else { return }
        let names = items.map(\.name)
        let missing = items.filter { !stickers.contains($0.name) }
        if missing.isEmpty { push(names); return }
        if items.count == 1 && askTrim(names, push: true) { return }
        let mode = UserDefaults.standard.string(forKey: "stickerMode") ?? "speed"
        start(.sticker, plan: [.sticker, .push])
        run("sticker.sh", missing.map { "gif/\($0.url.lastPathComponent)" }, env: ["MODE": mode], total: missing.count, then: {
            self.push(names, continuing: true)
        })
    }

    // MARK: Cắt đoạn

    /// Chế độ "tự chọn đoạn": làm một sticker từ video dài hơn 3s thì mở bảng cắt.
    private func askTrim(_ names: [String], push: Bool) -> Bool {
        guard UserDefaults.standard.string(forKey: "stickerMode") == "pick",
              names.count == 1, videoSeconds(names[0]) > 3.05 else { return false }
        openTrim(names[0], push: push)
        return true
    }

    func openTrim(_ name: String, push: Bool = false) {
        // Video chưa chuyển GIF vẫn cắt được, vì sticker lấy thẳng từ mp4
        guard !busy, let item = gifs.first(where: { $0.name == name }) ?? videos.first(where: { $0.name == name }) else { return }
        trimPush = push
        trim = item
    }

    func finishTrim(_ cut: Cut?) {
        guard let item = trim else { return }
        trim = nil
        guard let cut, !busy else { return }
        let push = trimPush || autoPush
        // Mỗi lần cắt là một mục mới trong thư viện, GIF cũ giữ nguyên
        let stamp = Date.now.formatted(Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        let made = "\(item.name)-cat\(stamp)"
        var env = ["START": String(format: "%.3f", cut.start), "LEN": String(format: "%.3f", cut.length), "OUT": made,
                   "SPEED": String(format: "%.3f", cut.speed), "MAXMB": "\(maxMB)"]
        env["CROP"] = cut.crop
        if let e = emojiByName[item.name] { setEmoji(e, for: made) }
        start(.sticker, plan: push ? [.sticker, .push] : [.sticker])
        run("sticker.sh", ["gif/\(item.name).gif"], env: env, total: 1, then: {
            // Đoạn cắt thuộc cùng loại với ảnh gốc
            for c in self.categories where self.members[c]?.contains(item.name) == true { self.store.addTag(made, c) }
            self.reloadCategories()
            self.deck = nil
            self.search = ""
            self.kind = .all
            self.period = .all
            self.section = .all
            self.picked = Set(self.gifs.filter { $0.name == made }.map(\.url))
            self.status = String(localized: "Đã thêm đoạn cắt vào thư viện.")
            if push { self.push([made], continuing: true) }
        })
    }

    // MARK: Telegram

    /// Chỉ đọc token từ Keychain khi thật sự cần (mở cài đặt hoặc đẩy sticker).
    func loadToken() {
        guard savedToken == nil else { return }
        token = TokenStore.load()
        savedToken = token
    }

    func saveToken() {
        guard let old = savedToken, old != token else { return }
        savedToken = token
        TokenStore.save(token)
    }

    func canPush() -> Bool {
        loadToken()
        guard !token.isEmpty, UserDefaults.standard.integer(forKey: "tgUser") != 0 else {
            status = String(localized: "Chưa cài bot Telegram (mục Cài đặt).")
            progress = Progress4()
            return false
        }
        return true
    }

    var packTitle: String { UserDefaults.standard.string(forKey: "packTitle") ?? "GifCat" }
    var defaultEmoji: String { UserDefaults.standard.string(forKey: "emoji") ?? "😺" }
    /// Tên gói trên Telegram của gói đã đổi tên hoặc thêm bằng link.
    var packNames: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "packNames") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "packNames") }
    }
    /// Các gói đã đẩy trước khi đổi cách đặt địa chỉ.
    var legacyPacks: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "legacyPacks") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "legacyPacks") }
    }
    /// Tính một lần rồi ghi lại, để đổi tên hay tạo gói khác không làm địa chỉ đổi theo.
    func setName(for title: String, bot: String) -> String {
        let name = Telegram.packName(title, bot: bot, stored: packNames, legacy: legacyPacks)
        if packNames[title] == nil { packNames[title] = name }
        return name
    }
    func emoji(for name: String) -> String { emojiByName[name] ?? defaultEmoji }

    func setEmoji(_ emoji: String, for name: String) {
        emojiByName[name] = emoji.isEmpty ? nil : emoji
        UserDefaults.standard.set(emojiByName, forKey: "emojiByName")
    }

    func push(_ names: [String], continuing: Bool = false, done finished: (@MainActor (Bool) -> Void)? = nil) {
        guard canPush() else { finished?(false); return }
        let user = UserDefaults.standard.integer(forKey: "tgUser")
        let title = packTitle
        let new = names.filter { !store.isPushed($0, pack: title) }
        if new.isEmpty { status = String(localized: "Các sticker này đã đẩy lên gói rồi."); progress = Progress4(); finished?(true); return }
        busy = true
        start(.push, plan: continuing ? nil : [.push])
        cancelled = false
        stop = { self.cancelled = true; self.stop = nil }
        Task {
            var done = 0
            do {
                for name in new {
                    if cancelled { throw CancellationError() }
                    progress.count = "\(done + 1)/\(new.count)"
                    status = String(localized: "Đang đẩy lên Telegram \(done + 1)/\(new.count)…")
                    var telegram = Telegram(token: token)
                    telegram.wait = { seconds in
                        for left in stride(from: seconds, to: 0, by: -1) {
                            if self.cancelled { throw CancellationError() }
                            self.status = String(localized: "Telegram bảo gửi chậm lại, đợi \(left) giây…")
                            try await Task.sleep(for: .seconds(1))
                        }
                        self.status = String(localized: "Đang đẩy lên Telegram \(done + 1)/\(new.count)…")
                    }
                    let set = setName(for: title, bot: try await telegram.botName())
                    packURL = try await telegram.push(
                        dir("sticker/\(name).webm"), user: user, name: set, packTitle: title, emoji: emoji(for: name))
                    store.addPushed(name, pack: title)
                    // Không đọc được mã sticker cũng không sao, sticker đã lên gói rồi
                    if let uid = (try? await telegram.stickerSet(set))?.stickers.last?.id {
                        store.setUID(uid, name: name, pack: title)
                    }
                    pushed.insert(name)
                    done += 1
                }
                finishProgress()
                status = String(localized: "Đã đẩy \(done) sticker lên Telegram.")
                if let packURL {
                    do {
                        try await Telegram(token: token).sendPack(packURL, to: user, added: done)
                        status += String(localized: " Bot đã gửi bộ sticker cho bạn.")
                    } catch {
                        status += String(localized: " Chưa gửi được tin nhắn: \(error.localizedDescription)")
                    }
                }
            } catch is CancellationError {
                progress = Progress4()
                status = String(localized: "Đã huỷ. Đẩy được \(done)/\(new.count).")
            } catch {
                progress.failed = true
                status = String(localized: "Đẩy được \(done)/\(new.count). Lỗi: \(error.localizedDescription)")
            }
            if held > 0 {
                status += String(localized: " Giữ lại \(held) GIF nghi trùng, xem mục Nghi trùng.")
                held = 0
            }
            stop = nil
            busy = false
            finished?(done == new.count)
        }
    }

    // MARK: Bàn phím

    /// Bỏ con trỏ khỏi ô nhập, không thì ô đó nuốt hết phím.
    func endTyping() { (NSApp.keyWindow ?? window)?.makeFirstResponder(nil) }

    /// Lấy link, file hoặc ảnh trong clipboard. `quietly`: từ khung thả nhanh, chạy ngầm qua hàng đợi.
    @discardableResult
    func pasteClipboard(quietly: Bool = false) -> Bool {
        let pb = NSPasteboard.general
        let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Nhiều link, mỗi dòng một cái, thì xếp hàng hết
        let links = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if !links.isEmpty, links.allSatisfy(Self.isLink) {
            if busy || quietly || links.count > 1 { enqueueLinks(links) }
            else { detail = nil; link = links[0]; download() }
            return true
        }
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { ImageImport.isImage($0) || videoExts.contains($0.pathExtension.lowercased()) }
        if !files.isEmpty {
            if quietly { addQuietly(files) } else { detail = nil; add(files) }
            return true
        }
        if text.isEmpty, let images = pb.readObjects(forClasses: [NSImage.self]) as? [NSImage], !images.isEmpty {
            if busy { status = String(localized: "Đang bận, đợi xong rồi dán lại.") } else { paste(images) }
            return true
        }
        if quietly { status = String(localized: "Clipboard không có link, ảnh hay video.") }
        return false
    }

    private static func isLink(_ text: String) -> Bool {
        if XDownload.tweetID(text) != nil { return true }
        guard text.hasPrefix("https://"), let u = URL(string: text) else { return false }
        return u.pathExtension.lowercased() == "mp4" || XDownload.isImageLink(u)
    }

    private func enqueueRest(_ urls: ArraySlice<URL>) { if !urls.isEmpty { enqueueLinks(urls.map(\.absoluteString)) } }

    /// Thả vào tai thỏ: mọi thứ đi qua hàng đợi.
    func addQuietly(_ urls: [URL]) {
        let own = ["gif", "mp4", "sticker"].map { dir($0).path + "/" }
        let good = urls.filter { u in
            guard u.isFileURL else { return u.scheme == "https" }
            return (ImageImport.isImage(u) || videoExts.contains(u.pathExtension.lowercased()))
                && !own.contains(where: u.path.hasPrefix) && !u.standardizedFileURL.path.contains("/gifcat-vault/")
        }
        if !good.isEmpty { enqueueLinks(good.map(\.absoluteString)) }
    }

    /// Phím một chữ trong màn xem ảnh.
    private func detailKey(_ key: String, _ item: Item) -> Bool {
        let hasVideo = FileManager.default.fileExists(atPath: dir("mp4/\(item.name).mp4").path)
        switch key {
        case "i": UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "detailInfo"), forKey: "detailInfo")
        case "p": if !busy && !store.isPushed(item.name, pack: packTitle) { pushItems([item]) }
        case "t": if !busy && hasVideo { openTrim(item.name) }
        case "r": if !busy && hasVideo { redo(item.name) }
        case "f": NSWorkspace.shared.activateFileViewerSelecting([item.url])
        default: return false
        }
        return true
    }

    /// Trả về true nếu đã xử lý phím.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let typing = NSApp.keyWindow?.firstResponder is NSText
        guard !blocked, let window, event.window === window else { return false }
        if section == .vault, flags.isEmpty { return vault.key(event) }
        if deck != nil { return swipeKey(event) }

        if flags == .command, key == "v", section.isPage == false, pasteClipboard() { return true }
        if event.keyCode == 53 { // Esc
            if detail != nil { detail = nil; return true }
            if multi || !picked.isEmpty { multi = false; clearSelection(); return true }
            if typing { endTyping(); return true }
            return false
        }
        guard !typing, section.isPage == false else { return false }
        if detail != nil {
            if flags.isEmpty, event.keyCode == 123 || event.keyCode == 124 { stepDetail(event.keyCode == 123 ? -1 : 1); return true }
            if flags.isEmpty, event.keyCode == 49 { // Space: video thì phát / dừng, ảnh thì đóng lại
                if detail?.isVideo == true { playback.toggle() } else { detail = nil }
                return true
            }
            if event.keyCode == 51 || event.keyCode == 117 { deleteTargets(); return true }
            if flags.isEmpty, let d = detail { return detailKey(key, d) }
            return false
        }
        if flags.isEmpty || flags == .shift {
            let step: Int? = switch event.keyCode {
            case 123, 126: -1
            case 124, 125: 1
            default: nil
            }
            if let step { move(step, vertically: event.keyCode == 125 || event.keyCode == 126, extend: flags == .shift); return true }
        }
        if flags == .command, key == "a" { selectAll(); return true }
        if event.keyCode == 51 || event.keyCode == 117 { deleteTargets(); return true } // Xoá
        if event.keyCode == 36 || event.keyCode == 49, !selection.isEmpty { openSelected(); return true } // Return, Space
        return false
    }
}

/// Dừng script cùng mọi ffmpeg nó đang chạy. Tạm dừng script trước để nó không chạy sang file kế tiếp.
func killTree(_ p: Process) {
    let pid = p.processIdentifier
    guard p.isRunning, pid > 0 else { return }
    kill(pid, SIGSTOP)
    func children(_ of: Int32) -> [Int32] {
        let find = Process(), out = Pipe()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        find.arguments = ["-P", "\(of)"]
        find.standardOutput = out
        guard (try? find.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        find.waitUntilExit()
        return text.split(separator: "\n").compactMap { Int32($0) }
    }
    func stop(_ of: Int32) {
        for c in children(of) { kill(c, SIGSTOP); stop(c); kill(c, SIGTERM); kill(c, SIGCONT) }
    }
    stop(pid)
    kill(pid, SIGTERM)
    kill(pid, SIGCONT)
}
