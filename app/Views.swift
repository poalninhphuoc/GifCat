import SwiftUI
import AppKit
import AVFoundation

/// Ảnh chỉ để nhìn: không giành cú bấm / kéo của thẻ chứa nó.
final class PassiveImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Giữ sẵn dữ liệu GIF vài ảnh kế tiếp để chuyển thẻ không khựng.
enum GifCache {
    nonisolated(unsafe) private static let cache: NSCache<NSURL, NSData> = {
        let c = NSCache<NSURL, NSData>()
        c.totalCostLimit = 80 * 1024 * 1024
        return c
    }()

    static func data(_ url: URL) -> Data? { cache.object(forKey: url as NSURL) as Data? }

    static func forget(_ url: URL) { cache.removeObject(forKey: url as NSURL) }

    @discardableResult
    private static func read(_ url: URL) -> Data? {
        if let d = data(url) { return d }
        guard let d = try? Data(contentsOf: url) else { return nil }
        cache.setObject(d as NSData, forKey: url as NSURL, cost: d.count)
        return d
    }

    static func load(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) { read(url) }.value
    }

    static func preload(_ urls: [URL]) {
        Task.detached(priority: .userInitiated) { for url in urls { read(url) } }
    }
}

struct GifView: NSViewRepresentable {
    let url: URL
    /// Tắt khi ảnh bị màn khác che, đỡ tốn máy.
    var animates = true
    /// Hiện tạm trong lúc đọc file GIF ở luồng nền.
    var poster: NSImage?
    func makeNSView(context: Context) -> NSImageView {
        let v = PassiveImageView()
        v.animates = true
        v.imageScaling = .scaleProportionallyUpOrDown
        v.unregisterDraggedTypes()
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        if let ready = GifCache.data(url) { v.image = NSImage(data: ready) }
        else {
            v.image = poster
            let url = url
            Task { @MainActor [weak v] in
                guard let data = await GifCache.load(url), let v else { return }
                v.image = NSImage(data: data)
            }
        }
        v.animates = animates && context.environment.appearsActive
        return v
    }
    func updateNSView(_ v: NSImageView, context: Context) {
        let run = animates && context.environment.appearsActive
        if v.animates != run { v.animates = run }
    }
}

// MARK: Lưới GIF

enum CardAction: CaseIterable {
    case push, sticker, cutout, trim, delete

    static let forVideo: [CardAction] = [.push, .trim, .delete]
    @MainActor static func forGif(_ name: String) -> [CardAction] {
        ImageImport.canCutout(name) ? [.push, .sticker, .cutout, .delete] : [.push, .sticker, .delete]
    }
    var icon: String {
        switch self {
        case .push: "paperplane.fill"
        case .sticker: "face.smiling"
        case .cutout: "wand.and.stars"
        case .trim: "scissors"
        case .delete: "trash"
        }
    }
    var help: String {
        switch self {
        case .push: String(localized: "Đẩy lên Telegram")
        case .sticker: String(localized: "Tạo sticker")
        case .cutout: String(localized: "Xoá nền ảnh")
        case .trim: String(localized: "Cắt đoạn làm sticker…")
        case .delete: String(localized: "Xoá…")
        }
    }
}

struct Card: View {
    let item: Item
    let picked: Bool
    let hasSticker: Bool
    let isPushed: Bool
    var hasGif = true
    var animates = true
    /// Ảnh vừa bấm / đang đứng bằng mũi tên.
    var focused = false
    var multi = false
    var busy = false
    var act: (CardAction) -> Void = { _ in }
    @State private var hover = false

    /// Mới: tải trong 24 giờ qua và chưa đẩy lên Telegram.
    private var isNew: Bool { !isPushed && item.date > Date.now.addingTimeInterval(-86_400) }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    PosterView(item: item)
                    // Chỉ đọc cả GIF / video khi thật sự cần chuyển động
                    if animates && (hover || focused) {
                        if item.isVideo { VideoPeek(asset: AVURLAsset(url: item.url)) }
                        else { GifView(url: item.url, poster: Posters.cached(item)).aspectRatio(item.ratio, contentMode: .fill) }
                    }
                }
                .scaleEffect(hover && !Motion.reduced ? 1.06 : 1)
            }
            .id(item.date)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: -6) {
                    if item.isVideo {
                        if hasGif { tag(String(localized: "Đã có GIF"), "checkmark") }
                        else { tag(String(localized: "Chưa chuyển"), "circle.dashed") }
                    }
                    if isPushed { tag(String(localized: "Đã đẩy"), "paperplane.fill") }
                    else if hasSticker { tag(String(localized: "Có sticker"), "face.smiling.inverse") }
                }
            }
            .overlay(alignment: .topLeading) {
                if multi {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.smoke)
                        .iconSwap(picked)
                        .shadow(radius: 2)
                        .padding(7)
                        .transition(Motion.pop(.topLeading))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.isVideo { LengthTag(item: item).padding(6).allowsHitTesting(false) }
                else if isNew {
                    Text("NEW")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.red, in: Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if hover && !multi { actions.transition(Motion.reduced ? .opacity : .offset(y: -8).combined(with: .opacity)) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(picked ? Color.ring : .primary.opacity(0.1), lineWidth: picked ? 3 : 1)
            }
            .background {
                // Chỉ thẻ đang rê mới có bóng, cả lưới đổ bóng thì nặng máy
                if hover { RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.35)).blur(radius: 10).offset(y: 7).padding(4).transition(.opacity) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .help("\(item.name) · \(byteText(item.size))")
            .scaleEffect(Motion.reduced ? 1 : multi && picked ? 0.94 : hover ? 1.02 : 1)
            .zIndex(hover ? 1 : 0)
            .animation(Motion.quick, value: hover)
            .animation(Motion.quick, value: picked)
            .animation(Motion.quick, value: multi)
            .onHover { hover = $0 }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            ForEach(item.isVideo ? CardAction.forVideo : CardAction.forGif(item.name), id: \.self) { action in
                OverlayButton(icon: action.icon) { act(action) }
                .disabled(busy)
                .tip(action.help)
            }
        }
        .padding(.top, 7)
    }

    private func tag(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .labelStyle(.iconOnly)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .hud()
            .padding(6)
    }
}

// MARK: Video gốc

struct VideoRow: View {
    let item: Item
    let picked: Bool
    let hasGif: Bool
    let hasSticker: Bool
    let isPushed: Bool
    let group: Int?
    let multi: Bool
    let trim: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            if multi {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(picked ? Color.ring : .secondary)
                    .iconSwap(picked)
                    .transition(Motion.pop())
            }
            PosterView(item: item)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.date.formatted(date: .numeric, time: .shortened) + (group.map { String(localized: " · nhóm trùng \($0)") } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if hasGif { Badge(text: String(localized: "Đã có GIF"), icon: "checkmark") }
            else { Badge(text: String(localized: "Chưa chuyển"), icon: "circle.dashed", on: false) }
            if hasSticker { Badge(text: "Sticker", icon: "face.smiling") }
            if isPushed { Badge(text: String(localized: "Đã đẩy"), icon: "paperplane") }
            Button(action: trim) { Image(systemName: "scissors") }
                .buttonStyle(.glass)
                .help("Cắt đoạn làm sticker…")
            Text(byteText(item.size)).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(picked ? 0.1 : hover ? 0.05 : 0))
        .animation(Motion.quick, value: hover)
        .animation(Motion.quick, value: picked)
        .animation(Motion.quick, value: multi)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
        .help(item.name)
    }
}

// MARK: Xem lớn

struct DetailView: View {
    @ObservedObject var m: Model
    let item: Item
    @AppStorage("detailInfo") private var showInfo = false

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Group {
                    if item.isVideo { VideoPlayerBox(asset: AVURLAsset(url: item.url), playback: m.playback) }
                    else {
                        GifView(url: item.url, poster: Posters.cached(item))
                            .contentShape(Rectangle())
                            .onDrag { NSItemProvider(object: item.url as NSURL) }
                    }
                }
                .id(item.url.path + "\(item.date)")
                .transition(Motion.step(m.stepSide))
            }
            .animation(Motion.quick, value: item.url)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Nền để ngoài: nằm chung ZStack thì mục đang rời đi bị nền che mất, chớp đen
            .background(.black)
            .clipped()
            .overlay(alignment: .leading) { arrow(-1, "chevron.left", String(localized: "Ảnh trước (←)")) }
            .overlay(alignment: .trailing) { arrow(1, "chevron.right", String(localized: "Ảnh sau (→)")) }
            // Chân video là thanh tua, nên dòng trạng thái nằm trên
            .overlay(alignment: item.isVideo ? .top : .bottom) {
                if m.busy || !m.progress.planned.isEmpty {
                    HStack(spacing: 8) {
                        Text(m.status).font(.callout).lineLimit(2)
                        CancelButton(m: m)
                    }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .hud()
                        .padding(12)
                }
            }

            if showInfo { info.transition(Motion.slide(.trailing)) }
            Divider()
            bar.zIndex(1)
        }
        .animation(Motion.smooth, value: showInfo)
        .background(Color(light: 0xf1f2f4, dark: 0x1d1e22))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.12)) }
        .shadow(radius: 30)
        .padding(28)
    }

    private func arrow(_ step: Int, _ icon: String, _ help: String) -> some View {
        OverlayButton(icon: icon, size: 40) { m.stepDetail(step) }
        .opacity(m.canStep(step) ? 1 : 0.25)
        .disabled(!m.canStep(step))
        .tip(help)
        .padding(12)
    }

    /// Thanh chức năng dọc bên phải.
    private var bar: some View {
        let name = item.name
        let pushedHere = m.store.isPushed(name, pack: m.packTitle)
        let hasVideo = FileManager.default.fileExists(atPath: dir("mp4/\(name).mp4").path)
        return VStack(spacing: 6) {
            tool(String(localized: "Đóng (Esc)"), "xmark") { m.detail = nil }
            Divider().frame(width: 24)
            tool(String(localized: "Thông tin") + "  (I)", showInfo ? "info.circle.fill" : "info.circle", on: showInfo) { showInfo.toggle() }
            tool(pushedHere ? String(localized: "Đã đẩy lên gói này") : String(localized: "Đẩy sticker lên Telegram") + "  (P)",
                 pushedHere ? "paperplane.fill" : "paperplane") { m.pushItems([item]) }
                .disabled(m.busy || pushedHere)
            Image(systemName: "hand.draw")
                .font(.system(size: 16))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(object: item.url as NSURL) }
                .tip(String(localized: "Giữ và kéo file này ra ngoài"), .leading)
            tool(String(localized: "Cắt đoạn làm sticker…") + "  (T)", "scissors") { m.openTrim(name) }
                .disabled(m.busy || !hasVideo)
            if !item.isVideo && ImageImport.canCutout(name) {
                tool(String(localized: "Xoá nền ảnh"), "wand.and.stars") { m.removeBackground([item]) }
                    .disabled(m.busy)
            }
            tool((m.hasGif(name) ? String(localized: "Làm lại GIF") : String(localized: "Chuyển GIF")) + "  (R)", "arrow.clockwise") { m.redo(name) }
                .disabled(m.busy || !hasVideo)
            tool(String(localized: "Chuyển vào khu ẩn…"), "lock") { m.askHide([name]) }
                .disabled(m.busy)
            tool(String(localized: "Hiện trong Finder") + "  (F)", "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Spacer()
            tool(String(localized: "Xoá…") + "  (⌫)", "trash") { item.isVideo ? m.askDeleteVideos([item]) : m.askDeleteGifs([item]) }
                .disabled(m.busy)
        }
        .padding(.vertical, 12)
        .frame(width: 52)
    }

    private func tool(_ title: String, _ icon: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .frame(width: 36, height: 36)
                .iconSwap(icon)
                .modifier(HoverFill(on: on))
        }
        .buttonStyle(PressStyle())
        .tip(title, .leading)
    }

    private var info: some View {
        let name = item.name
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(item.isVideo ? "Video" : "GIF") · \(byteText(item.size))").font(.title3.bold())
                Text(name).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                HStack(spacing: 6) {
                    if m.hasGif(name) { Badge(text: String(localized: "Có GIF"), icon: "checkmark") }
                    if m.stickers.contains(name) { Badge(text: String(localized: "Có sticker"), icon: "face.smiling") }
                    else { Badge(text: String(localized: "Chưa có sticker"), icon: "circle.dashed", on: false) }
                    if m.pushed.contains(name) { Badge(text: String(localized: "Đã đẩy"), icon: "paperplane") }
                }
                .labelStyle(.iconOnly)
                Text("Loại").foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(m.categories, id: \.self) { c in
                        let on = m.members[c]?.contains(name) == true
                        Button { m.toggleCategory(c, for: [name]) } label: {
                            Label(c, systemImage: on ? "checkmark" : "tag").lineLimit(1).frame(maxWidth: .infinity)
                                .padding(.vertical, 6).padding(.horizontal, 6)
                                .selectable(on, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .help(c)
                        .contextMenu { CategoryActions(m: m, name: c) }
                    }
                    Button { m.categoryDialog = .new(tagging: [name]) } label: {
                        Label("Loại mới…", systemImage: "plus").lineLimit(1).frame(maxWidth: .infinity)
                            .padding(.vertical, 6).padding(.horizontal, 6)
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3])).opacity(0.4) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Emoji cho sticker này").foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(quickEmojis, id: \.self) { e in
                        EmojiButton(emoji: e, on: m.emoji(for: name) == e) { m.setEmoji(e, for: name) }
                    }
                }
                TextField("Emoji khác", text: Binding(
                    get: { m.emoji(for: name) },
                    set: { m.setEmoji(String($0.suffix(1)), for: name) }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 280)
    }
}

// MARK: Bảng chọn khi bài có nhiều video

struct Chooser: View {
    let items: [XDownload.Media]
    let known: Set<String>
    let done: ([XDownload.Media]) -> Void
    @State private var picked: Set<URL>

    init(items: [XDownload.Media], known: Set<String>, done: @escaping ([XDownload.Media]) -> Void) {
        self.items = items
        self.known = known
        self.done = done
        _picked = State(initialValue: Set(items.filter { !known.contains($0.name) }.map(\.url)))
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Chọn video để chuyển GIF").font(.headline)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    ForEach(items) { item in
                        let on = picked.contains(item.url)
                        VStack(spacing: 6) {
                            AsyncImage(url: item.thumb) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                                .frame(height: 150)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            Label(known.contains(item.name) ? String(localized: "Đã có · \(item.label)") : item.label,
                                  systemImage: on ? "checkmark.circle.fill" : "circle").font(.caption)
                        }
                        .padding(8)
                        .glassEffect(on ? .regular.tint(Color.smoke.opacity(0.45)) : .regular,
                                     in: RoundedRectangle(cornerRadius: 18))
                        .contentShape(RoundedRectangle(cornerRadius: 18))
                        .onTapGesture { picked.formSymmetricDifference([item.url]) }
                    }
                }
                .padding(4)
            }
            HStack {
                Button("Huỷ") { done([]) }
                    .keyboardShortcut(.cancelAction)
                Button(picked.count == items.count ? String(localized: "Bỏ chọn") : String(localized: "Chọn tất cả")) {
                    picked = picked.count == items.count ? [] : Set(items.map(\.url))
                }
                Spacer()
                Button("Tải \(picked.count) video") { done(items.filter { picked.contains($0.url) }) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(picked.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 600, height: 470)
    }
}

// MARK: Cài đặt Telegram

struct TelegramSettings: View {
    @ObservedObject var m: Model
    @AppStorage("tgUser") private var user = 0
    @AppStorage("packTitle") private var title = "GifCat"
    @AppStorage("emoji") private var emoji = "😺"
    @AppStorage("autoPush") private var auto = false
    @AppStorage("notch") private var notch = true
    @AppStorage("menuBar") private var menuBar = true
    @AppStorage("notify") private var notify = true
    @State private var note = ""

    var body: some View {
        ScrollPage(title: String(localized: "Cài đặt"), actions: {}) {
            VStack(alignment: .leading, spacing: 14) {
                box("Bot") {
                    row("Token bot") {
                        SecureField("", text: $m.token, prompt: Text("Dán token vào đây"))
                            .onChange(of: m.token) { m.saveToken() }
                    }
                    row("ID Telegram") {
                        TextField("", value: $user, format: .number.grouping(.never))
                        Button("Lấy ID") {
                            Task {
                                do { user = try await Telegram(token: m.token).lastSender(); note = String(localized: "Đã lấy ID.") }
                                catch { note = error.localizedDescription }
                            }
                        }
                        .disabled(m.token.isEmpty)
                    }
                    Text("Tạo bot ở @BotFather, dán token, nhắn /start cho bot rồi bấm Lấy ID. Token nằm trong Keychain của máy.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let jpg = Bundle.main.url(forResource: "logo", withExtension: "jpg") {
                        Button("Đặt ảnh mèo làm ảnh bot") {
                            Task {
                                do {
                                    try await Telegram(token: m.token).setPhoto(jpg)
                                    note = String(localized: "Đã đổi ảnh bot.")
                                } catch { note = error.localizedDescription }
                            }
                        }
                        .disabled(m.token.isEmpty)
                    }
                    if !note.isEmpty { Text(note).font(.callout).fixedSize(horizontal: false, vertical: true) }
                }
                box(String(localized: "Bộ sticker")) {
                    row(String(localized: "Tên gói")) { TextField("", text: $title) }
                    row(String(localized: "Emoji mặc định")) { TextField("", text: $emoji).frame(width: 80); Spacer() }
                    row(String(localized: "Tự đẩy sau khi tạo sticker")) {
                        Toggle("", isOn: $auto).toggleStyle(.switch).labelsHidden()
                        Spacer()
                    }
                    if let url = m.packURL { Link(String(localized: "Mở gói sticker ↗"), destination: url) }
                }
                box(String(localized: "Tiện ích")) {
                    toggle(String(localized: "Thả nhanh ở tai thỏ"), $notch).disabled(!Notch.available)
                        .onChange(of: notch) { m.notch.update() }
                    toggle(String(localized: "Biểu tượng trên menu bar"), $menuBar)
                    toggle(String(localized: "Báo khi hàng đợi xong"), $notify)
                    Text(Notch.available ? String(localized: "Đưa chuột lên tai thỏ để dán link, hoặc kéo link, ảnh, video thả vào đó. Bật một trong hai mục đầu thì đóng cửa sổ app vẫn chạy.")
                                         : String(localized: "Màn hình này không có tai thỏ, dùng biểu tượng trên menu bar."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder)
        .onAppear { m.loadToken() }
    }

    private func toggle(_ label: String, _ on: Binding<Bool>) -> some View {
        row(label) { Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().accessibilityLabel(label); Spacer() }
    }

    private func box(_ head: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(head).font(.headline)
            content()
        }
        .card()
    }

    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 180, alignment: .leading)
            content()
        }
    }
}

// MARK: Tiến độ

struct StepsBar: View {
    let p: Progress4
    let busy: Bool
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Stage.allCases, id: \.self) { s in
                let done = p.done.contains(s)
                let now = p.current == s
                HStack(spacing: 6) {
                    if now && busy && !p.failed { ProgressView().controlSize(.small) }
                    else {
                        Image(systemName: now && p.failed ? "exclamationmark.circle.fill"
                              : done ? "checkmark.circle.fill" : "\(s.rawValue + 1).circle")
                            .foregroundStyle(now && p.failed ? .red : done ? Color.ring : .secondary)
                            .iconSwap(done)
                    }
                    Text(s.title).fontWeight(now ? .semibold : .regular)
                    if now && !p.count.isEmpty { Text(p.count).foregroundStyle(.secondary).monospacedDigit().rolling(p.count) }
                }
                .fixedSize()
                .opacity(p.planned.contains(s) ? (done || now ? 1 : 0.65) : 0.3)
                if s != .push {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: 3).frame(minWidth: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.ring).scaleEffect(x: done ? 1 : 0, anchor: .leading)
                        }
                        .animation(Motion.smooth, value: done)
                }
            }
            if !busy {
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .panel(14)
    }
}
