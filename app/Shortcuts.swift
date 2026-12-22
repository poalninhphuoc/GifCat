import SwiftUI
import AppKit

enum FocusTarget: Hashable { case link, search }

/// Các lệnh trên thanh menu. Phím ⌘V, ⌘A, mũi tên, Space, Delete xử lý ở Model.handleKey.
struct AppCommands: Commands {
    @ObservedObject var m: Model

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Cài đặt…") { m.go(.settings) }.keyboardShortcut(",")
            Menu("Ngôn ngữ") { LanguageChoices(m: m) }
        }
        CommandGroup(replacing: .newItem) {
            Button("Dán link vào ô tải") { m.focusField(.link) }.keyboardShortcut("l")
            Button("Chuyển GIF cho video mới") { m.convert() }.keyboardShortcut("g")
                .disabled(m.busy || m.waiting == 0)
            Button("Mở thư mục sticker") { NSWorkspace.shared.open(dir("sticker")) }.keyboardShortcut("o")
        }
        CommandMenu("Thư viện") {
            Button("Chế độ quẹt ảnh") { m.startSwipe() }.keyboardShortcut("d")
            Button("Tìm theo tên") { m.focusField(.search) }.keyboardShortcut("f")
            Button("Khoá khu ẩn") { m.vault.lock() }.keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Làm mới") { m.reload() }.keyboardShortcut("r")
            Button("Thu gọn thanh bên") {
                UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "sidebarSmall"), forKey: "sidebarSmall")
            }.keyboardShortcut("b")
            Divider()
            ForEach(Array(Section.numbered.enumerated()), id: \.element) { i, s in
                Button(s.title) { m.go(s) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        CommandMenu("Ảnh") {
            let none = m.busy || m.section.isPage || m.targets.isEmpty
            Button("Xem lớn  (Space)") { m.openSelected() }.disabled(m.selection.isEmpty)
            Button("Tạo sticker") { m.makeStickers(m.targets.map(\.url)) }.keyboardShortcut("k").disabled(none)
            Button("Đẩy sticker lên Telegram") { m.pushItems(m.targets) }
                .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(none)
            Button("Hiện trong Finder") { NSWorkspace.shared.activateFileViewerSelecting(m.targets.map(\.url)) }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(m.targets.isEmpty)
            Divider()
            Button("Xoá…  (⌫)") { m.deleteTargets() }.disabled(m.busy || m.targets.isEmpty)
        }
        CommandGroup(replacing: .help) {
            Button("Bảng phím tắt") { m.showHelp = true }.keyboardShortcut("/")
        }
    }
}

struct ShortcutHelp: View {
    let close: () -> Void
    private let groups: [(String, [(String, String)])] = [
        (String(localized: "Tải và chuyển"), [("⌘V", String(localized: "Dán link rồi tải luôn")), ("⌘L", String(localized: "Vào ô dán link")),
                           ("⌘G", String(localized: "Chuyển GIF cho video mới")), ("⌘O", String(localized: "Mở thư mục sticker"))]),
        (String(localized: "Xem và chọn"), [("← → ↑ ↓", String(localized: "Chuyển sang ảnh khác")), (String(localized: "⇧ + mũi tên"), String(localized: "Chọn thêm")),
                         (String(localized: "⌘ bấm"), String(localized: "Chọn thêm / bỏ một ảnh")), (String(localized: "⇧ bấm"), String(localized: "Chọn cả dải")),
                         ("⌘A", String(localized: "Chọn tất cả")), ("Space / ↩", String(localized: "Xem lớn; đang xem video: phát / dừng")), ("⌘D", String(localized: "Quẹt ảnh: ← bỏ qua, → đẩy")), ("Esc", String(localized: "Đóng, bỏ chọn"))]),
        (String(localized: "Khi đang xem ảnh"), [("← →", String(localized: "Ảnh trước / sau")), ("I", String(localized: "Thông tin")),
                            ("P", String(localized: "Đẩy lên Telegram")), ("T", String(localized: "Cắt đoạn làm sticker…")),
                            ("R", String(localized: "Làm lại GIF")), ("F", String(localized: "Hiện trong Finder"))]),
        (String(localized: "Với ảnh đã chọn"), [("⌘K", String(localized: "Tạo sticker")), ("⇧⌘P", String(localized: "Đẩy lên Telegram")),
                             ("⇧⌘R", String(localized: "Hiện trong Finder")), ("⌫", String(localized: "Xoá (có hỏi lại)"))]),
        (String(localized: "Lọc và mở"), [("⌘1 … ⌘4", String(localized: "Tất cả / chưa sticker / có sticker / đã đẩy")),
                       ("⌘5 … ⌘8", String(localized: "Các mục video gốc")), ("⌘9", String(localized: "Nghi trùng")), ("⌘F", String(localized: "Tìm theo tên")), ("⌘R", String(localized: "Làm mới")),
                       ("⌘,", String(localized: "Cài đặt")), ("⇧⌘L", String(localized: "Khoá khu ẩn")), ("⌘B", String(localized: "Thu gọn thanh bên")), ("⌘/", String(localized: "Bảng này"))]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Phím tắt").font(.title2.bold())
            HStack(alignment: .top, spacing: 28) {
                column(Array(groups.prefix(2)))
                column(Array(groups.suffix(3)))
            }
            HStack {
                Spacer()
                Button("Đóng", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 660)
    }

    private func column(_ list: [(String, [(String, String)])]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(list, id: \.0) { title, rows in
                Text(title).font(.headline).padding(.top, 6)
                ForEach(rows, id: \.0) { key, what in
                    HStack(spacing: 10) {
                        Text(key).font(.callout.monospaced())
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .frame(width: 100, alignment: .leading)
                        Text(what).font(.callout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Ngôn ngữ giao diện. "Theo máy" là bỏ lựa chọn riêng của app.
enum AppLanguage: String, CaseIterable {
    case auto, vi, en

    static var current: AppLanguage { AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .auto }

    var name: String {
        switch self {
        case .auto: String(localized: "Theo máy")
        case .vi: "Tiếng Việt"
        case .en: "English"
        }
    }

    /// Chữ trong app chỉ nạp lúc khởi động, nên đổi xong thì mở lại app.
    @MainActor func apply() {
        guard self != Self.current else { return }
        let store = UserDefaults.standard
        store.set(rawValue, forKey: "language")
        if self == .auto { store.removeObject(forKey: "AppleLanguages") } else { store.set([rawValue], forKey: "AppleLanguages") }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }
}

struct LanguageChoices: View {
    @ObservedObject var m: Model

    var body: some View {
        ForEach(AppLanguage.allCases, id: \.self) { language in
            Toggle(language.name, isOn: Binding(get: { AppLanguage.current == language }, set: { _ in language.apply() }))
                .disabled(m.busy) // đang tải / đẩy thì đừng tắt app giữa chừng
        }
    }
}
