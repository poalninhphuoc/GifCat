import SwiftUI
import AppKit
import AVFoundation

extension Color {
    /// Màu tự đổi theo chế độ sáng / tối.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: 1)
        })
    }
    static let smoke = Color(light: 0x4a4e57, dark: 0x747a86)     // nền nút chính
    static let ring = Color(light: 0x4a4e57, dark: 0xe8e9ec)      // viền đang chọn
}

struct SmokeBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(light: 0xf7f8f9, dark: 0x2a2c30), Color(light: 0xdfe1e4, dark: 0x18191c),
                                Color(light: 0xeceef0, dark: 0x212327)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

extension View {
    func panel(_ radius: CGFloat = 18) -> some View { glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius)) }
}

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

    static func preload(_ urls: [URL]) {
        Task.detached(priority: .userInitiated) {
            for url in urls where data(url) == nil {
                if let d = try? Data(contentsOf: url) { cache.setObject(d as NSData, forKey: url as NSURL, cost: d.count) }
            }
        }
    }
}

struct GifView: NSViewRepresentable {
    let url: URL
    /// Tắt khi ảnh bị màn khác che, đỡ tốn máy.
    var animates = true
    func makeNSView(context: Context) -> NSImageView {
        let v = PassiveImageView()
        v.animates = true
        v.imageScaling = .scaleProportionallyUpOrDown
        v.unregisterDraggedTypes()
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.image = GifCache.data(url).flatMap { NSImage(data: $0) } ?? NSImage(contentsOf: url)
        v.animates = animates && context.environment.appearsActive
        return v
    }
    func updateNSView(_ v: NSImageView, context: Context) {
        let run = animates && context.environment.appearsActive
        if v.animates != run { v.animates = run }
    }
}

struct Badge: View {
    let text: String
    let icon: String
    var on = true
    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(on ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: Capsule())
            .overlay { if !on { Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3])).opacity(0.4) } }
            .foregroundStyle(on ? .primary : .secondary)
    }
}

// MARK: Nhãn hiện ngay khi rê vào nút

private struct Tip: ViewModifier {
    let text: String
    let edge: Edge
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .onHover { hover = $0 }
            .overlay(alignment: alignment) {
                if hover {
                    // Khung 0 điểm đặt ở mép nút, nhãn tràn ra phía ngoài nên không đè lên nút
                    Text(text)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 7))
                        .fixedSize()
                        .frame(width: sideways ? 0 : nil, height: sideways ? nil : 0, alignment: inward)
                        .offset(x: edge == .leading ? -8 : edge == .trailing ? 8 : 0,
                                y: edge == .top ? -6 : edge == .bottom ? 6 : 0)
                        .allowsHitTesting(false)
                }
            }
            .zIndex(hover ? 1 : 0)
            .accessibilityLabel(text)
    }

    private var sideways: Bool { edge == .leading || edge == .trailing }

    /// Cạnh của nhãn áp vào nút: ngược với phía nhãn nằm.
    private var inward: Alignment {
        switch edge {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
    }

    private var alignment: Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

extension View {
    func tip(_ text: String, _ edge: Edge = .top) -> some View { modifier(Tip(text: text, edge: edge)) }
}

// MARK: Lưới GIF

enum CardAction: CaseIterable {
    case push, sticker, delete
    var icon: String {
        switch self {
        case .push: "paperplane.fill"
        case .sticker: "face.smiling"
        case .delete: "trash"
        }
    }
    var help: String {
        switch self {
        case .push: String(localized: "Đẩy lên Telegram")
        case .sticker: String(localized: "Tạo sticker")
        case .delete: String(localized: "Xoá…")
        }
    }
}

struct Card: View {
    let item: Item
    let picked: Bool
    let hasSticker: Bool
    let isPushed: Bool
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
            .overlay { GifView(url: item.url, animates: animates && (hover || focused)).id(item.date).aspectRatio(item.ratio, contentMode: .fill) }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)
            .overlay(alignment: .bottomLeading) {
                if isPushed { tag(String(localized: "Đã đẩy"), "paperplane.fill") }
                else if hasSticker { tag(String(localized: "Có sticker"), "face.smiling.inverse") }
            }
            .overlay(alignment: .topLeading) {
                if multi {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.smoke)
                        .shadow(radius: 2)
                        .padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isNew {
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
                if hover && !multi { actions }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(picked ? Color.ring : .primary.opacity(0.1), lineWidth: picked ? 3 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .help("\(item.name) · \(byteText(item.size))")
            .scaleEffect(hover ? 1.035 : 1)
            .zIndex(hover ? 1 : 0)
            .animation(.snappy(duration: 0.18), value: hover)
            .animation(.snappy(duration: 0.18), value: picked)
            .onHover { hover = $0 }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            ForEach(CardAction.allCases, id: \.self) { action in
                Button { act(action) } label: {
                    Image(systemName: action.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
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
            .foregroundStyle(.white)
            .background(.black.opacity(0.62), in: Capsule())
            .padding(6)
    }
}

// MARK: Video gốc

struct Thumb: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "film").foregroundStyle(.secondary) }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: url) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 192, height: 192)
            if let frame = try? await generator.image(at: .zero).image {
                image = NSImage(cgImage: frame, size: .zero)
            }
        }
    }
}

struct VideoRow: View {
    let item: Item
    let picked: Bool
    let hasGif: Bool
    let hasSticker: Bool
    let isPushed: Bool
    let group: Int?
    let trim: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: picked ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(picked ? Color.ring : .secondary)
            Thumb(url: item.url)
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
        .background(picked ? Color.primary.opacity(0.09) : .clear)
        .contentShape(Rectangle())
        .help(item.name)
    }
}

// MARK: Xem lớn

struct DetailView: View {
    @ObservedObject var m: Model
    let item: Item
    @AppStorage("detailInfo") private var showInfo = false
    private let quick = ["😺", "😂", "😍", "😎", "😭", "🔥", "👍"]

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.black
                GifView(url: item.url).id(item.url.path + "\(item.date)")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .leading) { arrow(-1, "chevron.left", String(localized: "Ảnh trước (←)")) }
            .overlay(alignment: .trailing) { arrow(1, "chevron.right", String(localized: "Ảnh sau (→)")) }
            .overlay(alignment: .bottom) {
                if m.busy || !m.progress.planned.isEmpty {
                    HStack(spacing: 8) {
                        Text(m.status).font(.callout).foregroundStyle(.white).lineLimit(2)
                        CancelButton(m: m)
                    }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(12)
                }
            }

            if showInfo { info }
            Divider()
            bar.zIndex(1)
        }
        .background(Color(light: 0xf1f2f4, dark: 0x1d1e22))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.12)) }
        .shadow(radius: 30)
        .padding(28)
    }

    private func arrow(_ step: Int, _ icon: String, _ help: String) -> some View {
        Button { m.stepDetail(step) } label: {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.55), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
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
            tool(String(localized: "Cắt đoạn làm sticker…") + "  (T)", "scissors") { m.openTrim(name) }
                .disabled(m.busy || !hasVideo)
            tool(String(localized: "Làm lại GIF") + "  (R)", "arrow.clockwise") { m.redo(name) }
                .disabled(m.busy || !hasVideo)
            tool(String(localized: "Hiện trong Finder") + "  (F)", "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Spacer()
            tool(String(localized: "Xoá…") + "  (⌫)", "trash") { m.askDeleteGifs([item]) }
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
                .background(.primary.opacity(on ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .tip(title, .leading)
    }

    private var info: some View {
        let name = item.name
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("GIF · \(byteText(item.size))").font(.title3.bold())
                Text(name).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                HStack(spacing: 6) {
                    Badge(text: String(localized: "Có GIF"), icon: "checkmark")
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
                                .background(.primary.opacity(on ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.ring : .primary.opacity(0.1)) }
                                .contentShape(Rectangle())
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
                    ForEach(quick, id: \.self) { e in
                        Button { m.setEmoji(e, for: name) } label: {
                            Text(e).font(.title3)
                                .frame(width: 36, height: 36)
                                .background(.primary.opacity(m.emoji(for: name) == e ? 0.16 : 0.04),
                                            in: RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(m.emoji(for: name) == e ? Color.ring : .primary.opacity(0.1))
                                }
                        }
                        .buttonStyle(.plain)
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
    @State private var note = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Cài đặt Telegram").font(.title2.bold())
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
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .onAppear { m.loadToken() }
    }

    private func box(_ head: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(head).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .panel()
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
                    }
                    Text(s.title).fontWeight(now ? .semibold : .regular)
                    if now && !p.count.isEmpty { Text(p.count).foregroundStyle(.secondary).monospacedDigit() }
                }
                .fixedSize()
                .opacity(p.planned.contains(s) ? (done || now ? 1 : 0.65) : 0.3)
                if s != .push {
                    Rectangle().fill(done ? Color.ring : Color.primary.opacity(0.12)).frame(height: 2).frame(minWidth: 6)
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

/// Chỉ hiện khi đang có việc huỷ được.
struct CancelButton: View {
    @ObservedObject var m: Model

    var body: some View {
        if let stop = m.stop {
            Button("Huỷ", action: stop).buttonStyle(.glass).controlSize(.small)
        }
    }
}
