import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var m: Model
    @FocusState private var focus: FocusTarget?
    @AppStorage("maxMB") private var maxMB = 5
    @AppStorage("autoPush") private var autoPush = false
    @AppStorage("stickerMode") private var mode = "speed"
    @AppStorage("appearance") private var appearance = "auto"
    @State private var monitor: Any?

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 215, ideal: 230, max: 280)
        } detail: {
            ZStack {
                SmokeBackground()
                if m.section == .settings { TelegramSettings(m: m) }
                else if m.section == .packs { PacksView(m: m) }
                else { library }
            }
        }
        .overlay {
            ZStack {
                if m.deck != nil { SwipeView(m: m, motion: m.motion).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.88), value: m.deck != nil)
        }
        .overlay {
            if let item = m.detail {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { m.detail = nil }
                    DetailView(m: m, item: item).frame(maxWidth: 980, maxHeight: 660)
                }
            }
        }
        .toolbar(removing: .title)
        .tint(.smoke)
        .sheet(isPresented: Binding(get: { !m.choices.isEmpty }, set: { if !$0 { m.choices = [] } })) {
            Chooser(items: m.choices, known: m.known) { chosen in
                m.choices = []
                m.fetch(chosen)
            }
        }
        .sheet(item: $m.trim) { item in TrimView(name: item.name) { m.finishTrim($0) } }
        .alert(m.deletion?.title ?? "", isPresented: Binding(get: { m.deletion != nil }, set: { if !$0 { m.deletion = nil } }),
               presenting: m.deletion) { d in
            Button("Chuyển vào Thùng rác", role: .destructive) { m.perform(d) }
            Button("Huỷ", role: .cancel) {}
        } message: { Text($0.message) }
        .sheet(isPresented: $m.showHelp) { ShortcutHelp { m.showHelp = false } }
        .onChange(of: m.focusRequest) {
            if let target = m.focusRequest { focus = target; m.focusRequest = nil }
        }
        .dropDestination(for: URL.self) { urls, _ in m.add(urls); return true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.reload() }
        .onAppear {
            applyAppearance()
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { event in
                    MainActor.assumeIsolated { event.type == .scrollWheel ? m.handleScroll(event) : m.handleKey(event) } ? nil : event
                }
            }
        }
        .onChange(of: appearance) { applyAppearance() }
        .frame(minWidth: 960, minHeight: 600)
    }

    private func applyAppearance() {
        NSApp.appearance = appearance == "light" ? NSAppearance(named: .aqua)
            : appearance == "dark" ? NSAppearance(named: .darkAqua) : nil
    }

    // MARK: Thanh bên

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                Text("GifCat").font(.title2.bold())
            }
            .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    head(String(localized: "Thư viện"))
                    ForEach([Section.all, .noSticker, .hasSticker, .pushed], id: \.self) { sideRow($0) }
                    head(String(localized: "Video gốc"))
                    ForEach([Section.videos, .videosDone, .videosNew, .videosDup], id: \.self) { sideRow($0) }
                }
            }
            sideRow(.packs)
            sideRow(.settings)
            Button { m.showHelp = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard").frame(width: 18)
                    Text("Phím tắt")
                    Spacer()
                    Text("⌘/").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Picker("", selection: $appearance) {
                Text("Tự động").tag("auto")
                Text("Sáng").tag("light")
                Text("Tối").tag("dark")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.top, 6)
        }
        .padding(10)
    }

    private func head(_ text: String) -> some View {
        Text(text).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 12).padding(.leading, 8)
    }

    private func sideRow(_ s: Section) -> some View {
        Button {
            m.section = s
            m.detail = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: s.icon).frame(width: 18)
                Text(s.title).lineLimit(1)
                Spacer(minLength: 4)
                if !s.isPage {
                    Text("\(m.items(in: s).count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(m.section == s ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .fontWeight(m.section == s ? .semibold : .regular)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Thư viện

    var library: some View {
        VStack(spacing: 10) {
            linkBar
            if !m.progress.planned.isEmpty {
                StepsBar(p: m.progress, busy: m.busy) { m.progress = Progress4() }
            }
            toolbar
            HStack(spacing: 6) {
                if m.busy && m.progress.planned.isEmpty { ProgressView().controlSize(.small) }
                Text(m.status).lineLimit(1).truncationMode(.middle).help(m.status)
                Spacer()
                Text("\(m.visible.count) mục").monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if m.section.isVideo { videoList } else { grid }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .safeAreaInset(edge: .bottom) {
            if !m.selection.isEmpty || m.multi { dock.padding(.bottom, 14) }
        }
    }

    var linkBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "link").foregroundStyle(.secondary)
            TextField("Dán link video X hoặc .mp4 — bấm ⌘V là tải luôn", text: $m.link)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focus, equals: .link)
                .onSubmit { m.download() }
            Toggle("Tự đẩy Telegram", isOn: $autoPush)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()
                .foregroundStyle(autoPush ? .primary : .secondary)
                .help(autoPush ? String(localized: "Đang bật: tải xong là tạo sticker và đẩy lên Telegram luôn")
                               : String(localized: "Đang tắt: tải xong chỉ chuyển GIF, bạn tự chọn cái để đẩy"))
            Button { m.download() } label: { Label("Tải về", systemImage: "arrow.down.circle.fill") }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(m.link.isEmpty || m.busy)
                .help("Tải về (↩). Dán và tải luôn: ⌘V")
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect()
    }

    var toolbar: some View {
        HStack(spacing: 8) {
            Text(m.section.title).font(.title2.bold()).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Tìm theo tên", text: $m.search).textFieldStyle(.plain)
                    .focused($focus, equals: .search)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(width: 150)
            .glassEffect()
            Menu {
                Picker("Loại", selection: $m.kind) { ForEach(KindFilter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
                Picker("Ngày", selection: $m.period) { ForEach(DateFilter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
                Picker("Xếp", selection: $m.sort) { ForEach(SortOrder.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
            } label: {
                Label("Lọc & xếp", systemImage: m.kind == .all && m.period == .all
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .fixedSize()
            if m.waiting > 0 {
                Button { m.convert() } label: { Label("Chuyển GIF (\(m.waiting))", systemImage: "wand.and.stars") }
                    .buttonStyle(.glassProminent)
                    .disabled(m.busy)
            }
            if !m.section.isVideo {
                Button { m.toggleMulti() } label: {
                    Label(m.multi ? String(localized: "Xong") : String(localized: "Chọn nhiều"), systemImage: m.multi ? "checkmark.circle.fill" : "checklist")
                }
                .buttonStyle(.glass)
                .help("Bấm ảnh nào tích ảnh đó (Esc để thoát)")
                Button { m.startSwipe() } label: { Label("Quẹt", systemImage: "rectangle.stack") }
                    .buttonStyle(.glassProminent)
                    .help("Xem từng ảnh, quẹt để đẩy Telegram (⌘D)")
            }
            if m.section.isVideo {
                Button("Chọn hết bản xoá được") { m.selectDeletable() }
                    .buttonStyle(.glass)
                    .disabled(m.visible.isEmpty)
            } else {
                Menu {
                    options
                    Divider()
                    Button("Chuyển GIF cho video mới") { m.convert() }.disabled(m.busy)
                    Button("Mở thư mục sticker") { NSWorkspace.shared.open(dir("sticker")) }
                } label: { Image(systemName: "slider.horizontal.3") }
                .fixedSize()
                .help("Tuỳ chọn chuyển đổi")
            }
        }
    }

    @ViewBuilder var options: some View {
        Picker("Sticker", selection: $mode) {
            Text("Tua cho vừa 3s").tag("speed")
            Text("Cắt 3s đầu").tag("cut")
            Text("Tự chọn đoạn (video dài)").tag("pick")
        }
        Picker("GIF tối đa", selection: $maxMB) {
            ForEach(1...20, id: \.self) { Text("≤ \($0) MB").tag($0) }
        }
    }

    var grid: some View {
        ScrollViewReader { proxy in
        ScrollView {
            if m.visible.isEmpty { empty }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(m.groups) { group in
                    if group.id.isEmpty { cards(group.items) }
                    else { timeline(group) }
                }
            }
            .padding(4)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                let rail: CGFloat = m.sort == .newest || m.sort == .oldest ? railWidth : 0
                m.columns = max(1, Int((width - 8 - rail + 12) / (140 + 12)))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { m.clearSelection() }
        .onChange(of: m.cursor) { if let c = m.cursor { proxy.scrollTo(c) } }
        }
    }

    private var railWidth: CGFloat { 22 }

    /// Một mốc: chấm và đường dọc bên trái, tiêu đề, rồi các ảnh.
    private func timeline(_ group: TimeGroup) -> some View {
        let all = group.items.allSatisfy { m.picked.contains($0.url) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(group.id).font(.headline)
                Text("\(group.items.count) ảnh").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(all ? String(localized: "Bỏ chọn nhóm") : String(localized: "Chọn nhóm")) { m.toggleGroup(group) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            cards(group.items)
        }
        .padding(.bottom, 22)
        .padding(.leading, railWidth)
        .overlay(alignment: .topLeading) {
            VStack(spacing: 4) {
                Circle().fill(Color.ring).frame(width: 9, height: 9).padding(.top, 4)
                Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 2)
            }
            .frame(width: 10)
            .allowsHitTesting(false)
        }
    }

    private func cards(_ items: [Item]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(items) { item in
                let name = item.name
                Card(item: item, picked: m.picked.contains(item.url), hasSticker: m.stickers.contains(name),
                     isPushed: m.pushed.contains(name), animates: m.deck == nil && m.detail == nil,
                     focused: m.cursor == item.url && m.picked.contains(item.url),
                     multi: m.multi, busy: m.busy) { action in
                        switch action {
                        case .view: m.detail = item
                        case .push: m.pushItems([item])
                        case .sticker: m.makeStickers([item.url])
                        case .delete: m.askDeleteGifs([item])
                        }
                    }
                    .onTapGesture { m.click(item.url, NSEvent.modifierFlags) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        m.picked.insert(item.url)
                        m.detail = item
                    })
                    .onDrag { NSItemProvider(object: item.url as NSURL) }
                    .contextMenu { gifMenu(item) }
                    .id(item.url)
            }
        }
    }

    @ViewBuilder func gifMenu(_ item: Item) -> some View {
        let targets = m.picked.contains(item.url) ? m.selection : [item]
        Button { m.detail = item } label: { Label("Xem lớn", systemImage: "eye") }
        Button { m.pushItems(targets) } label: { Label("Đẩy sticker lên Telegram", systemImage: "paperplane") }.disabled(m.busy)
        Button { m.makeStickers(targets.map(\.url)) } label: { Label("Tạo sticker", systemImage: "face.smiling") }.disabled(m.busy)
        Button { m.openTrim(item.name) } label: { Label("Cắt đoạn làm sticker…", systemImage: "scissors") }
            .disabled(m.busy || !FileManager.default.fileExists(atPath: dir("mp4/\(item.name).mp4").path))
        Button { NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.url)) } label: { Label("Hiện trong Finder", systemImage: "folder") }
        Button { m.redo(item.name) } label: { Label("Làm lại GIF này", systemImage: "arrow.clockwise") }
            .disabled(m.busy || !FileManager.default.fileExists(atPath: dir("mp4/\(item.name).mp4").path))
        Divider()
        Button(role: .destructive) { m.askDeleteGifs(targets) } label: { Label("Xoá…", systemImage: "trash") }.disabled(m.busy)
    }

    var videoList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Video đã có GIF thì xoá được cho nhẹ máy. Sổ vẫn nhớ tên nên dán lại link cũ sẽ không tải trùng.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                if m.visible.isEmpty { empty }
                else {
                    LazyVStack(spacing: 0) {
                        ForEach(m.visible) { item in
                            let group = m.section == .videosDup
                                ? m.duplicates.firstIndex { $0.contains(item) }.map { $0 + 1 } : nil
                            VideoRow(item: item, picked: m.picked.contains(item.url), hasGif: m.hasGif(item.name),
                                     hasSticker: m.stickers.contains(item.name), isPushed: m.pushed.contains(item.name),
                                     group: group) { m.openTrim(item.name) }
                                // Ở danh sách, bấm là tích/bỏ tích; Shift chọn cả dải
                                .onTapGesture { m.click(item.url, NSEvent.modifierFlags) }
                                .simultaneousGesture(TapGesture(count: 2).onEnded { NSWorkspace.shared.open(item.url) })
                                .contextMenu {
                                    Button { m.openTrim(item.name) } label: { Label("Cắt đoạn làm sticker…", systemImage: "scissors") }.disabled(m.busy)
                                    Button { NSWorkspace.shared.open(item.url) } label: { Label("Phát video", systemImage: "play") }
                                    Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Label("Hiện trong Finder", systemImage: "folder") }
                                    Button(role: .destructive) { m.askDeleteVideos([item]) } label: { Label("Xoá…", systemImage: "trash") }.disabled(m.busy)
                                }
                            Divider()
                        }
                    }
                    .panel(16)
                    .padding(2)
                }
            }
        }
    }

    private var empty: some View {
        let filtered = !m.search.isEmpty || m.kind != .all || m.period != .all
        return ContentUnavailableView(
            filtered ? String(localized: "Không có mục khớp bộ lọc") : String(localized: "Chưa có gì ở đây"),
            systemImage: filtered ? "line.3.horizontal.decrease.circle" : m.section.icon,
            description: Text(m.section == .all && !filtered ? String(localized: "Dán link hoặc kéo video mp4 vào cửa sổ này.") : ""))
            .padding(.top, 60)
    }

    // MARK: Thanh chọn nhiều

    var dock: some View {
        let chosen = m.selection
        return HStack(spacing: 10) {
            if m.section.isVideo {
                Text("Đã chọn \(chosen.count) video · \(byteText(chosen.reduce(0) { $0 + $1.size }))").fontWeight(.semibold)
                Button(role: .destructive) { m.askDeleteVideos(chosen) } label: { Label("Chuyển vào Thùng rác…", systemImage: "trash") }
                    .buttonStyle(.glass)
            } else {
                Text("Đã chọn \(chosen.count)").fontWeight(.semibold).fixedSize()
                if m.multi {
                    Button { m.selectAll() } label: { Label("Tất cả", systemImage: "checkmark.circle") }
                        .buttonStyle(.glass).help("⌘A")
                }
                Group {
                Button { m.makeStickers(chosen.map(\.url)) } label: { Label("Tạo sticker", systemImage: "face.smiling") }
                    .buttonStyle(.glass).help("⌘K")
                Button { m.pushItems(chosen) } label: { Label("Đẩy Telegram", systemImage: "paperplane") }
                    .buttonStyle(.glass).help("⇧⌘P")
                Menu { options } label: { Label("Tuỳ chọn", systemImage: "slider.horizontal.3") }.fixedSize()
                Button(role: .destructive) { m.askDeleteGifs(chosen) } label: { Label("Xoá…", systemImage: "trash") }
                    .buttonStyle(.glass)
                }
                .disabled(chosen.isEmpty)
            }
        }
        .controlSize(.large)
        .disabled(m.busy)
        .padding(10)
        .glassEffect()
    }
}

@main
struct GifCatApp: App {
    @StateObject private var m = Model()

    var body: some Scene {
        Window("GifCat", id: "main") { ContentView(m: m) }
            .defaultSize(width: 1100, height: 740)
            .commands { AppCommands(m: m) }
    }
}
