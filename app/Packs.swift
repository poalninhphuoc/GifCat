import SwiftUI
import AppKit

/// Màn "Gói sticker": xem và sửa các gói bot đã tạo trên Telegram.
/// Bot API không liệt kê được gói, nên danh sách lấy từ sổ của app (và gói thêm bằng link).
struct PacksView: View {
    @ObservedObject var m: Model
    @AppStorage("packTitle") private var current = "GifCat"
    @State private var titles: [String] = []
    @State private var selected = ""
    @State private var set: StickerSet?
    @State private var setName = ""
    @State private var thumbs: [String: NSImage] = [:]
    @State private var loading = false
    @State private var working = false
    @State private var note = ""
    @State private var prompt: Prompt?
    @State private var input = ""
    @State private var confirm: Confirm?

    private enum Prompt { case new, link, rename, emoji(StickerSet.Sticker) }
    private enum Confirm { case pack, sticker(StickerSet.Sticker) }

    private var telegram: Telegram { Telegram(token: m.token) }
    /// Đang đẩy sticker hay đang sửa gói thì khoá các nút.
    private var locked: Bool { m.busy || loading || working }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if m.token.isEmpty {
                    Text("Chưa cài bot Telegram (mục Cài đặt Telegram).").foregroundStyle(.secondary)
                    Button("Cài đặt Telegram…") { m.section = .settings }.buttonStyle(.glass)
                } else {
                    chips
                    detail
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
        .onAppear {
            m.loadToken()
            refreshTitles()
            selected = current
        }
        .task(id: selected) { await load() }
        .alert(promptTitle, isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { p in
            TextField("", text: $input)
            Button("Lưu") { submit(p) }
            Button("Huỷ", role: .cancel) {}
        }
        .alert(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { c in
            Button("Xoá", role: .destructive) { perform(c) }
            Button("Huỷ", role: .cancel) {}
        } message: { _ in
            Text("Xoá trên Telegram, không hoàn tác được. GIF và sticker trên máy vẫn giữ.")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Gói sticker").font(.title2.bold())
            Spacer()
            Button { ask(.new, "") } label: { Label("Gói mới", systemImage: "plus") }.buttonStyle(.glass)
            Button { ask(.link, "") } label: { Label("Thêm bằng link", systemImage: "link") }.buttonStyle(.glass)
                .disabled(m.token.isEmpty || locked)
            Button { Task { await load() } } label: { Label("Tải lại", systemImage: "arrow.clockwise") }.buttonStyle(.glass)
                .disabled(m.token.isEmpty || locked)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(titles, id: \.self) { title in
                    Button { selected = title } label: {
                        HStack(spacing: 6) {
                            if title == current { Image(systemName: "checkmark.circle.fill") }
                            Text(title)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(selected == title ? 0.16 : 0.06), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(set?.title ?? selected).font(.headline)
                if let set { Text("\(set.stickers.count) sticker").foregroundStyle(.secondary) }
                if loading || working { ProgressView().controlSize(.small) }
                Spacer()
                if selected == current {
                    Text("Đang đẩy vào gói này").font(.callout).foregroundStyle(.secondary)
                } else {
                    Button("Đẩy vào gói này") { current = selected }.buttonStyle(.glass).disabled(m.busy)
                }
            }
            if set != nil {
                HStack(spacing: 8) {
                    Button { if let link { NSWorkspace.shared.open(link) } } label: { Label("Mở trên Telegram", systemImage: "paperplane") }
                    Button {
                        guard let link else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link.absoluteString, forType: .string)
                        note = String(localized: "Đã chép link gói.")
                    } label: { Label("Chép link", systemImage: "doc.on.doc") }
                    Button { ask(.rename, set?.title ?? selected) } label: { Label("Đổi tên", systemImage: "pencil") }.disabled(locked)
                    Button(role: .destructive) { confirm = .pack } label: { Label("Xoá gói…", systemImage: "trash") }.disabled(locked)
                }
                .buttonStyle(.glass)
            }
            if !note.isEmpty { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let set {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 130), spacing: 10)], spacing: 10) {
                    ForEach(set.stickers) { cell($0, first: $0.id == set.stickers.first?.id) }
                }
            } else if !loading {
                Text("Gói này chưa có trên Telegram. Đẩy sticker đầu tiên là gói được tạo.").foregroundStyle(.secondary)
                if selected != current {
                    Button("Bỏ khỏi danh sách") { forget(selected) }.buttonStyle(.glass).disabled(locked)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    private func cell(_ s: StickerSet.Sticker, first: Bool) -> some View {
        VStack(spacing: 4) {
            Group {
                if let image = thumbs[s.id] { Image(nsImage: image).resizable().scaledToFit() }
                else { Image(systemName: "face.smiling").font(.largeTitle).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            Menu {
                actions(s, first: first)
            } label: { Text(s.emoji) }
            .fixedSize()
            .disabled(locked)
        }
        .padding(8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .contextMenu { actions(s, first: first).disabled(locked) }
    }

    @ViewBuilder private func actions(_ s: StickerSet.Sticker, first: Bool) -> some View {
        Button { ask(.emoji(s), s.emoji) } label: { Label("Đổi emoji", systemImage: "face.smiling") }
        Button { change { try await telegram.moveToFront(s.fileID) } } label: { Label("Đưa lên đầu gói", systemImage: "arrow.up.to.line") }
            .disabled(first)
        Divider()
        Button(role: .destructive) { confirm = .sticker(s) } label: { Label("Gỡ khỏi gói…", systemImage: "trash") }
    }

    private var link: URL? { URL(string: "https://t.me/addstickers/\(setName)") }

    private var promptTitle: String {
        switch prompt {
        case .new: String(localized: "Tên gói mới")
        case .link: String(localized: "Dán link gói (t.me/addstickers/…)")
        case .rename: String(localized: "Tên mới của gói")
        case .emoji: String(localized: "Emoji của sticker")
        case nil: ""
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .pack: String(localized: "Xoá cả gói “\(set?.title ?? selected)”?")
        case .sticker: String(localized: "Gỡ sticker này khỏi gói?")
        case nil: ""
        }
    }

    private func ask(_ p: Prompt, _ text: String) {
        input = text
        prompt = p
    }

    private func refreshTitles() {
        titles = Swift.Set(m.store.packTitles() + m.packNames.keys + [current]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func load() async {
        let title = selected
        guard !title.isEmpty, !m.token.isEmpty else { return }
        set = nil
        note = ""
        thumbs = [:]
        loading = true
        do {
            let name = m.setName(for: title, bot: try await telegram.botName())
            let found = try await telegram.stickerSet(name)
            guard title == selected else { return } // đã bấm sang gói khác
            setName = name
            set = found
            loading = false
            for s in found?.stickers ?? [] {
                guard let thumb = s.thumbID, let data = try? await telegram.download(thumb), title == selected else { continue }
                thumbs[s.id] = NSImage(data: data)
            }
        } catch {
            guard title == selected, !Task.isCancelled else { return } // lượt bị huỷ không báo lỗi
            loading = false
            note = error.localizedDescription
        }
    }

    /// Sửa trên Telegram rồi đọc lại gói.
    private func change(_ work: @escaping () async throws -> Void) {
        guard !locked else { return }
        working = true
        Task {
            do {
                try await work()
                await load()
            } catch {
                note = error.localizedDescription
            }
            working = false
        }
    }

    private func submit(_ p: Prompt) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch p {
        case .new:
            guard !m.busy else { return }
            current = text
            refreshTitles()
            selected = text
        case .link:
            add(text)
        case .rename:
            let old = selected, name = setName
            guard text != old else { return }
            guard !titles.contains(text) else { note = String(localized: "Đã có gói tên này."); return }
            change {
                try await telegram.renameSet(name, title: text)
                m.store.renamePack(old, to: text)
                m.packNames[old] = nil
                m.packNames[text] = name
                m.legacyPacks.remove(old)
                if current == old { current = text }
                refreshTitles()
                selected = text
            }
        case .emoji(let s):
            change { try await telegram.setStickerEmoji(s.fileID, emoji: text) }
        }
    }

    private func add(_ text: String) {
        guard !locked else { return }
        let name = URL(string: text)?.lastPathComponent ?? text
        working = true
        Task {
            do {
                let bot = try await telegram.botName()
                guard name.lowercased().hasSuffix("_by_\(bot)".lowercased()) else {
                    throw AppError(String(localized: "Bot chỉ sửa được gói do chính nó tạo (link kết thúc bằng _by_\(bot))."))
                }
                guard let found = try await telegram.stickerSet(name) else {
                    throw AppError(String(localized: "Không tìm thấy gói này."))
                }
                // Gói đã có trong danh sách thì chỉ cần chọn lại
                var title = titles.first { m.setName(for: $0, bot: bot) == name } ?? found.title
                if titles.contains(title), m.setName(for: title, bot: bot) != name { title += " (\(name))" }
                m.packNames[title] = name
                refreshTitles()
                selected = title
            } catch {
                note = error.localizedDescription
            }
            working = false
        }
    }

    private func perform(_ c: Confirm) {
        let title = selected, name = setName
        switch c {
        case .pack:
            change {
                try await telegram.deleteSet(name)
                forget(title)
            }
        case .sticker(let s):
            change {
                try await telegram.deleteSticker(s.fileID)
                m.store.removeUID(s.id, pack: title)
                m.reload()
            }
        }
    }

    /// Bỏ gói khỏi sổ của app, các GIF trong đó được coi là chưa đẩy.
    private func forget(_ title: String) {
        m.store.removePack(title)
        m.packNames[title] = nil
        m.legacyPacks.remove(title)
        m.packURL = nil
        m.reload()
        refreshTitles()
        selected = current
    }
}
