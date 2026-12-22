import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Dung lượng từng phần, dọn nhanh, sao lưu và khôi phục.
struct StorageView: View {
    @ObservedObject var m: Model
    @State private var sizes: [(name: String, icon: String, bytes: Int)] = []
    @State private var warn = false
    @State private var lockedWarn = false

    var body: some View {
        ScrollPage(title: Section.storage.title, actions: {}) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    if m.busy { ProgressView().controlSize(.small) }
                    Text(m.status).foregroundStyle(.secondary).lineLimit(2)
                }
                .font(.callout)
                usage
                clean
                heavy
                backup
            }
            .frame(maxWidth: 720, alignment: .leading)
        }
        .task(id: "\(m.gifs.count)/\(m.videos.count)/\(m.stickers.count)/\(m.busy)") { sizes = await Task.detached { Self.measure() }.value }
        .alert("Bản sao lưu có mục xem được", isPresented: $warn) {
            Button("Vẫn sao lưu") { save() }
            Button("Huỷ", role: .cancel) {}
        } message: { Text("Các mục “chỉ ẩn” không được mã hoá, nên ai mở file zip cũng xem được. Mục đã mã hoá thì vẫn an toàn.") }
        .alert("Khu ẩn đang khoá", isPresented: $lockedWarn) {
            Button("Mở khu ẩn") { m.section = .vault }
            Button("Vẫn khôi phục", role: .destructive) { load(allowLocked: true) }
            Button("Huỷ", role: .cancel) {}
        } message: { Text("Khi khu ẩn còn khoá, app không biết mục nào đã ẩn, nên ảnh đã ẩn có thể hiện lại trong thư viện. Hãy mở khu ẩn rồi khôi phục.") }
    }

    private func load(allowLocked: Bool = false) {
        if m.vault.state == .locked && !allowLocked { lockedWarn = true; return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        if panel.runModal() == .OK, let url = panel.url { m.restoreBackup(url, allowLocked: allowLocked) }
    }

    nonisolated private static func measure() -> [(name: String, icon: String, bytes: Int)] {
        func size(_ folders: URL...) -> Int {
            folders.reduce(0) { sum, folder in
                let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
                return (all?.compactMap { try? ($0 as? URL)?.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? []).reduce(sum, +)
            }
        }
        return [("GIF", "photo", size(dir("gif"))), (String(localized: "Video gốc"), "film.stack", size(dir("mp4"))),
                ("Sticker", "face.smiling", size(dir("sticker"))), (String(localized: "Ảnh gốc"), "photo.on.rectangle", size(dir("img"))),
                (String(localized: "Khu ẩn"), "lock.fill", size(dir("vault"), dir(".hidden"))),
                (String(localized: "Ảnh bìa tạm"), "square.grid.3x3", size(Posters.folder))]
    }

    private var usage: some View {
        let total = sizes.reduce(0) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Đang dùng").font(.headline); Spacer(); Text(byteText(total)).font(.headline).monospacedDigit() }
            ForEach(sizes, id: \.name) { row in
                HStack(spacing: 10) {
                    Image(systemName: row.icon).frame(width: 20).foregroundStyle(.secondary)
                    Text(row.name).frame(width: 110, alignment: .leading)
                    GeometryReader { geo in
                        Capsule().fill(.primary.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.ring).frame(width: total > 0 ? max(row.bytes > 0 ? 4 : 0, geo.size.width * CGFloat(row.bytes) / CGFloat(total)) : 0)
                            }
                    }
                    .frame(height: 8)
                    Text(byteText(row.bytes)).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                }
            }
        }
        .card()
    }

    private var clean: some View {
        let done = m.items(in: .videosDone)
        let extra = m.duplicates.flatMap { $0.dropFirst() }
        let names = Set((m.gifs + m.videos).map(\.name))
        let orphans = m.stickers.subtracting(names).sorted().map { dir("sticker/\($0).webm") }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Dọn nhanh").font(.headline)
            line(String(localized: "Video gốc đã có GIF"), done.count, done.reduce(0) { $0 + $1.size }) { m.askDeleteVideos(done) }
            line(String(localized: "Video trùng nhau (giữ một bản)"), extra.count, extra.reduce(0) { $0 + $1.size }) { m.askDeleteVideos(extra) }
            line(String(localized: "Sticker không còn GIF hay video"), orphans.count, orphans.reduce(0) { $0 + Item($1).size }) {
                m.deletion = Deletion(title: String(localized: "Xoá \(orphans.count) sticker?"),
                                      message: String(localized: "Các file này sẽ vào Thùng rác. Sticker đã đẩy trên Telegram vẫn còn."), urls: orphans)
            }
            HStack {
                Text("Ảnh bìa tạm (app tự làm lại khi cần)")
                Spacer()
                Button("Xoá") { Posters.clear(); Task { sizes = await Task.detached { Self.measure() }.value } }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.regular)
        .card()
    }

    private func line(_ title: String, _ count: Int, _ bytes: Int, _ act: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(count == 0 ? String(localized: "Không có") : "\(count) · \(byteText(bytes))").monospacedDigit().foregroundStyle(.secondary)
            Button("Dọn…", action: act).disabled(count == 0 || m.busy)
        }
    }

    private var heavy: some View {
        let top = (m.gifs + m.videos).sorted { $0.size > $1.size }.prefix(8)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Nặng nhất").font(.headline)
            ForEach(top) { item in
                HStack(spacing: 10) {
                    PosterView(item: item).frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text(item.isVideo ? "Video" : "GIF").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(byteText(item.size)).monospacedDigit().foregroundStyle(.secondary)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "folder") }.help("Hiện trong Finder")
                    Button { item.isVideo ? m.askDeleteVideos([item]) : m.askDeleteGifs([item]) } label: { Image(systemName: "trash") }
                        .disabled(m.busy).help("Xoá…")
                }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .card()
    }

    private var backup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sao lưu & khôi phục").font(.headline)
            Text("Bản sao lưu gồm GIF, video, sticker, loại, emoji, dấu đã đẩy, cài đặt và khu ẩn. Không kèm token bot. Khôi phục chỉ thêm phần còn thiếu, không ghi đè.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Sao lưu…") { if Backup.hasHidden(workDir) { warn = true } else { save() } }.buttonStyle(.glassProminent)
                Button("Khôi phục…") { load() }.buttonStyle(.glass)
            }
            .disabled(m.busy)
        }
        .card()
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        let day = Date.now.formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "GifCat-sao-luu-\(day).zip"
        if panel.runModal() == .OK, let url = panel.url { m.backup(to: url) }
    }

}

extension Model {
    func backup(to url: URL) {
        guard !busy else { return }
        busy = true
        status = String(localized: "Đang sao lưu…")
        let settings = Backup.settings()
        // Chép sổ ngay tại đây, vì chỉ luồng chính được dùng sổ
        let book = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-\(UUID().uuidString).db")
        let copied = store.copy(to: book)
        Task {
            let problem: String? = await Task.detached {
                defer { try? FileManager.default.removeItem(at: book) }
                do {
                    try Backup.create(root: workDir, book: { copied && (try? FileManager.default.moveItem(at: book, to: $0)) != nil }, settings: settings, to: url)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            busy = false
            status = problem.map { String(localized: "Có lỗi: \($0)") } ?? String(localized: "Đã sao lưu vào \(url.lastPathComponent).")
            if problem == nil { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    func restoreBackup(_ url: URL, allowLocked: Bool = false) {
        guard !busy else { return }
        // Khu ẩn có thể tự khoá trong lúc đang chọn file
        if vault.state == .locked && !allowLocked {
            status = String(localized: "Khu ẩn vừa khoá. Mở lại rồi khôi phục.")
            return
        }
        let hidden = Set(vault.entries.map(\.name))
        busy = true
        status = String(localized: "Đang khôi phục…")
        Task {
            let result: Result<Backup.Report, Error> = await Task.detached {
                Result {
                    try Backup.restore(url, root: workDir, hidden: hidden) { book, settings in
                        nonisolated(unsafe) let settings = settings
                        DispatchQueue.main.sync {
                            MainActor.assumeIsolated {
                                self.store.merge(from: book)
                                Backup.apply(settings)
                                self.emojiByName = UserDefaults.standard.dictionary(forKey: "emojiByName") as? [String: String] ?? [:]
                            }
                        }
                    }
                }
            }.value
            busy = false
            reload()
            vault.reloaded()
            switch result {
            case .failure(let e): status = String(localized: "Có lỗi: \(e.localizedDescription)")
            case .success(let r):
                status = String(localized: "Đã khôi phục \(r.added) file, bỏ qua \(r.skipped) file đã có.")
                if r.hidden > 0 { status += String(localized: " Bỏ qua \(r.hidden) file đang ở khu ẩn.") }
                if r.vaultSkipped { status += String(localized: " Máy đang có khu ẩn nên phần khu ẩn mã hoá trong bản sao lưu được bỏ qua.") }
            }
        }
    }
}
