import SwiftUI
import AppKit

private enum LinkTip { case push, download }

struct ContentView: View {
    @ObservedObject var m: Model
    @FocusState private var focus: FocusTarget?
    @AppStorage("maxMB") private var maxMB = 5
    @AppStorage("autoPush") private var autoPush = false
    @AppStorage("stickerMode") private var mode = "speed"
    @AppStorage("appearance") private var appearance = "auto"
    @State private var monitor: Any?
    @AppStorage("sidebarSmall") private var small = false
    @State private var detailWidth: CGFloat = 800
    @State private var barTip: LinkTip?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: small ? 76 : 230)
                .background(Color.primary.opacity(0.04))
                .zIndex(1)
            Divider().ignoresSafeArea()
            ZStack {
                SmokeBackground()
                if m.section == .settings { TelegramSettings(m: m) }
                else if m.section == .packs { PacksView(m: m) }
                else { library }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if let barTip, !covered {
                    TipLabel(text: barTipText(barTip))
                        .padding(.top, 4)
                        .padding(.trailing, 12)
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .animation(.snappy(duration: 0.22), value: small)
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
        .modifier(CategoryDialogs(m: m))
        .toolbar(removing: .title)
        // Thanh tiêu đề giống nhau ở mọi màn. Khi có lớp phủ thì thay bằng một món trong suốt:
        // gỡ hết thì macOS thu thanh lại, cả giao diện bị nhảy.
        .toolbar {
            if covered {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 28).accessibilityHidden(true) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { linkBar.frame(width: max(260, detailWidth - 250)) }
                ToolbarItemGroup(placement: .primaryAction) { linkActions }
            }
        }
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
            if let target = m.focusRequest {
                // Ô nằm trên thanh tiêu đề không nghe @FocusState, phải trỏ thẳng bằng AppKit
                if target == .link { focusLinkField() } else { focus = target }
                m.focusRequest = nil
            }
        }
        .dropDestination(for: URL.self) { urls, _ in m.add(urls); return true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.reload() }
        .onChange(of: m.detail?.url) { if m.detail != nil { m.endTyping() } }
        .onAppear {
            applyAppearance()
            // Mở app không tự nhảy con trỏ vào ô nhập, để phím tắt dùng được ngay
            DispatchQueue.main.async { m.endTyping() }
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { event in
                    MainActor.assumeIsolated { event.type == .scrollWheel ? m.handleScroll(event) : m.handleKey(event) } ? nil : event
                }
            }
        }
        .onChange(of: appearance) { applyAppearance() }
        .frame(minWidth: 960, minHeight: 600)
    }

    private func focusLinkField() {
        let hint = String(localized: "Dán link video X hoặc .mp4 — bấm ⌘V là tải luôn")
        func find(_ v: NSView) -> NSTextField? {
            if let t = v as? NSTextField, t.placeholderString == hint || t.placeholderAttributedString?.string == hint { return t }
            return v.subviews.lazy.compactMap(find).first
        }
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let root = window.contentView?.superview,
              let field = find(root) else { return }
        window.makeFirstResponder(field)
    }

    private func applyAppearance() {
        NSApp.appearance = appearance == "light" ? NSAppearance(named: .aqua)
            : appearance == "dark" ? NSAppearance(named: .darkAqua) : nil
    }

    // MARK: Thanh bên

    var sidebar: some View {
        VStack(alignment: small ? .center : .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                if !small {
                    Text("GifCat").font(.title2.bold())
                    Spacer(minLength: 0)
                    collapseButton
                }
            }
            .padding(.bottom, 4)
            if small { collapseButton }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    head(String(localized: "Thư viện"))
                    ForEach([Section.all, .noSticker, .hasSticker, .pushed, .similar], id: \.self) { sideRow($0) }
                    categoryHead
                    ForEach(m.categories, id: \.self) { c in
                        sideRow(.category(c)).contextMenu { CategoryActions(m: m, name: c) }
                    }
                    head(String(localized: "Video gốc"))
                    ForEach([Section.videos, .videosDone, .videosNew, .videosDup], id: \.self) { sideRow($0) }
                }
            }
            .scrollClipDisabled(small) // để nhãn rê chuột không bị cắt
            .zIndex(1)
            sideRow(.packs)
            sideRow(.settings)
            Button { m.showHelp = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard").frame(width: 18)
                    if !small {
                        Text("Phím tắt")
                        Spacer()
                        Text("⌘/").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SideTip(text: String(localized: "Phím tắt") + "  (⌘/)", on: small))
            languageMenu
            appearancePicker.padding(.top, 6)
        }
        .padding(10)
    }

    private var languageMenu: some View {
        Menu { LanguageChoices(m: m) } label: {
            HStack(spacing: 8) {
                Image(systemName: "globe").frame(width: 18)
                if !small {
                    Text("Ngôn ngữ")
                    Spacer()
                    Text(AppLanguage.current.name).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .modifier(SideTip(text: String(localized: "Ngôn ngữ"), on: small))
    }

    private var collapseButton: some View {
        Button { small.toggle() } label: {
            Image(systemName: "sidebar.left").font(.system(size: 15))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .tip((small ? String(localized: "Mở rộng thanh bên") : String(localized: "Thu gọn thanh bên")) + "  (⌘B)",
             small ? .trailing : .bottom)
    }

    @ViewBuilder private var appearancePicker: some View {
        if small {
            // Hẹp quá không đủ 3 ô: một nút bấm xoay vòng
            let next = appearance == "auto" ? "light" : appearance == "light" ? "dark" : "auto"
            Button { appearance = next } label: {
                Image(systemName: appearance == "auto" ? "circle.lefthalf.filled" : appearance == "light" ? "sun.max" : "moon")
                    .frame(width: 36, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tip(appearance == "auto" ? String(localized: "Tự động") : appearance == "light" ? String(localized: "Sáng") : String(localized: "Tối"), .trailing)
        } else {
            Picker("", selection: $appearance) {
                Image(systemName: "circle.lefthalf.filled").accessibilityLabel("Tự động").help("Tự động").tag("auto")
                Image(systemName: "sun.max").accessibilityLabel("Sáng").help("Sáng").tag("light")
                Image(systemName: "moon").accessibilityLabel("Tối").help("Tối").tag("dark")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    @ViewBuilder private func head(_ text: String) -> some View {
        if small { Divider().frame(width: 28).padding(.vertical, 8).frame(maxWidth: .infinity) }
        else { Text(text).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 12).padding(.leading, 8) }
    }

    @ViewBuilder private var categoryHead: some View {
        if small {
            head("")
            Button { m.categoryDialog = .new(tagging: []) } label: {
                Image(systemName: "plus").frame(maxWidth: .infinity).padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .tip(String(localized: "Loại mới…"), .trailing)
        } else {
            HStack {
                head(String(localized: "Loại"))
                Spacer()
                Button { m.categoryDialog = .new(tagging: []) } label: {
                    Image(systemName: "plus").frame(width: 24, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.top, 12)
                .padding(.trailing, 4)
                .help("Loại mới…")
                .accessibilityLabel("Loại mới…")
            }
        }
    }

    private func sideRow(_ s: Section) -> some View {
        Button {
            m.section = s
            m.detail = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: s.icon).frame(width: 18)
                if !small {
                    Text(s.title).lineLimit(1)
                    Spacer(minLength: 4)
                    if !s.isPage {
                        Text("\(m.items(in: s).count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(m.section == s ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .fontWeight(m.section == s ? .semibold : .regular)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SideTip(text: s.isPage ? s.title : "\(s.title) · \(m.items(in: s).count)", on: small))
    }

    // MARK: Thư viện

    var library: some View {
        VStack(spacing: 10) {
            if !m.progress.planned.isEmpty {
                StepsBar(p: m.progress, busy: m.busy) { m.progress = Progress4() }
            }
            toolbar.zIndex(1)
            HStack(spacing: 6) {
                if m.busy && m.progress.planned.isEmpty { ProgressView().controlSize(.small) }
                Text(m.status).lineLimit(1).truncationMode(.middle).help(m.status)
                CancelButton(m: m)
                Spacer()
                Text("\(m.visible.count) mục").monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if m.section.isVideo { videoList } else { grid }
        }
        .pagePadding()
        .safeAreaInset(edge: .bottom) {
            if m.multi || (m.section.isVideo && !m.selection.isEmpty) { dock.padding(.bottom, 14) }
        }
    }

    /// Màn xem ảnh / quẹt đang phủ lên cửa sổ.
    private var covered: Bool { m.detail != nil || m.deck != nil }

    /// Tải từ màn Cài đặt / Gói sticker thì về thư viện để thấy tiến độ.
    private func startDownload() {
        if m.section.isPage, !m.link.isEmpty { m.section = .all }
        m.download()
    }

    private func barTipText(_ tip: LinkTip) -> String {
        switch tip {
        case .download: String(localized: "Tải về (↩). Dán và tải luôn: ⌘V")
        case .push: autoPush ? String(localized: "Đang bật: tải xong là tạo sticker và đẩy lên Telegram luôn")
                             : String(localized: "Đang tắt: tải xong chỉ chuyển GIF, bạn tự chọn cái để đẩy")
        }
    }

    var linkBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(.secondary)
            TextField("Dán link video X hoặc .mp4 — bấm ⌘V là tải luôn", text: $m.link)
                .textFieldStyle(.plain)
                .focused($focus, equals: .link)
                .onSubmit { startDownload() }
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder var linkActions: some View {
        Toggle(isOn: $autoPush) {
            Label("Tự đẩy Telegram", systemImage: autoPush ? "paperplane.fill" : "paperplane").labelStyle(.iconOnly)
        }
        .onHover { barTip = $0 ? .push : nil }
        Button { startDownload() } label: { Label("Tải về", systemImage: "arrow.down.circle.fill").labelStyle(.iconOnly) }
            .disabled(m.link.isEmpty || m.busy)
            .onHover { barTip = $0 ? .download : nil }
    }

    var toolbar: some View {
        PageHeader(title: m.section.title) {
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
                Picker("Nguồn", selection: $m.kind) { ForEach(KindFilter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
                Picker("Ngày", selection: $m.period) { ForEach(DateFilter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
                Picker("Xếp", selection: $m.sort) { ForEach(SortOrder.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
            } label: {
                Label("Lọc & xếp", systemImage: m.kind == .all && m.period == .all
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .labelStyle(.iconOnly)
            }
            .fixedSize()
            .tip(String(localized: "Lọc & xếp"), .bottom)
            if m.waiting > 0 {
                Button { m.convert() } label: { Label("Chuyển GIF (\(m.waiting))", systemImage: "wand.and.stars") }
                    .buttonStyle(.glassProminent)
                    .disabled(m.busy)
                    .tip(String(localized: "Chuyển GIF cho video mới") + "  (⌘G)", .bottom)
            }
            if m.section == .similar {
                Button { m.selectExtras() } label: { Label("Chọn bản thừa", systemImage: "checklist.checked") }
                    .buttonStyle(.glass)
                    .disabled(m.visible.isEmpty)
                    .tip(String(localized: "Chọn mọi bản trừ bản đầu mỗi nhóm"), .bottom)
            }
            if !m.section.isVideo {
                Button { m.toggleMulti() } label: {
                    Label(m.multi ? String(localized: "Xong") : String(localized: "Chọn nhiều"), systemImage: m.multi ? "checkmark.circle.fill" : "checklist")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .tip(m.multi ? String(localized: "Xong") + "  (Esc)" : String(localized: "Chọn nhiều"), .bottom)
                Button { m.startSwipe() } label: { Label("Quẹt", systemImage: "rectangle.stack").labelStyle(.iconOnly) }
                    .buttonStyle(.glassProminent)
                    .tip(String(localized: "Quẹt") + "  (⌘D)", .bottom)
            }
            if m.section.isVideo {
                Button { m.selectDeletable() } label: { Label("Chọn hết bản xoá được", systemImage: "checklist").labelStyle(.iconOnly) }
                    .tip(String(localized: "Chọn hết bản xoá được"), .bottom)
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
                .tip(String(localized: "Tuỳ chọn"), .bottom)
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
        .onTapGesture { m.endTyping(); m.clearSelection() }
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
                Button { m.toggleGroup(group) } label: { Image(systemName: all ? "checkmark.circle.fill" : "checkmark.circle") }
                    .help(all ? String(localized: "Bỏ chọn nhóm") : String(localized: "Chọn nhóm"))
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
                        case .push: m.pushItems([item])
                        case .sticker: m.makeStickers([item.url])
                        case .delete: m.askDeleteGifs([item])
                        }
                    }
                    .onTapGesture { m.click(item.url, NSEvent.modifierFlags) }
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
        Menu { CategoryMenu(m: m, names: targets.map(\.name)) } label: { Label("Gắn loại", systemImage: "tag") }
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
            description: Text(filtered ? "" : emptyHint))
            .padding(.top, 60)
    }

    private var emptyHint: String {
        switch m.section {
        case .all: String(localized: "Dán link hoặc kéo video mp4 vào cửa sổ này.")
        case .similar: String(localized: "Không thấy GIF nào nhìn giống nhau.")
        case .category: String(localized: "Ở màn Tất cả, bấm Chọn nhiều, tích ảnh rồi bấm Gắn loại.")
        default: ""
        }
    }

    // MARK: Thanh chọn nhiều

    var dock: some View {
        let chosen = m.selection
        return HStack(spacing: 10) {
            if m.section.isVideo {
                Text("Đã chọn \(chosen.count) video · \(byteText(chosen.reduce(0) { $0 + $1.size }))").fontWeight(.semibold)
                dockButton("Chuyển vào Thùng rác…", "trash") { m.askDeleteVideos(chosen) }
            } else {
                Text("\(chosen.count)").font(.title3.weight(.semibold)).monospacedDigit().padding(.horizontal, 6)
                    .tip(String(localized: "Đã chọn \(chosen.count)"))
                dockButton("Chọn tất cả", "checkmark.circle", hint: "⌘A") { m.selectAll() }
                Group {
                    dockButton("Tạo sticker", "face.smiling", hint: "⌘K") { m.makeStickers(chosen.map(\.url)) }
                    dockButton("Đẩy lên Telegram", "paperplane", hint: "⇧⌘P") { m.pushItems(chosen) }
                    Menu { CategoryMenu(m: m, names: chosen.map(\.name)) } label: { Label("Gắn loại", systemImage: "tag").labelStyle(.iconOnly) }
                        .fixedSize()
                        .tip(String(localized: "Gắn loại"))
                    Menu { options } label: { Label("Tuỳ chọn", systemImage: "slider.horizontal.3").labelStyle(.iconOnly) }
                        .fixedSize()
                        .tip(String(localized: "Tuỳ chọn"))
                    dockButton("Xoá…", "trash", hint: "⌫") { m.askDeleteGifs(chosen) }
                }
                .disabled(chosen.isEmpty)
                dockButton("Xong", "xmark", hint: "Esc") { m.toggleMulti() }
            }
        }
        .controlSize(.large)
        .disabled(m.busy)
        .padding(10)
        .glassEffect()
    }

    private func dockButton(_ title: LocalizedStringResource, _ icon: String, hint: String = "", action: @escaping () -> Void) -> some View {
        let name = String(localized: title)
        return Button(action: action) { Label(name, systemImage: icon).labelStyle(.iconOnly) }
            .buttonStyle(.glass)
            .tip(hint.isEmpty ? name : "\(name)  (\(hint))")
    }
}

/// Nhãn bên phải, chỉ cần khi thanh bên đang thu gọn.
private struct SideTip: ViewModifier {
    let text: String
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.tip(text, .trailing) } else { content }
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
