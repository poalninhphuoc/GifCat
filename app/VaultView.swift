import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers

/// Trạng thái khu ẩn trong lúc app chạy: mở / khoá, tự khoá, ảnh bìa và file tạm.
@MainActor
final class VaultSession: ObservableObject {
    enum State { case none, locked, open }

    let vault: Vault
    @Published var state: State
    @Published var entries: [Vault.Entry] = []
    @Published var detail: Vault.Entry?
    @Published var error = ""
    @Published var working = false
    /// Mã khôi phục vừa tạo, đang chờ người dùng chép lại.
    @Published var code: String?
    /// Vừa mở bằng mã khôi phục: phải đặt mật khẩu mới.
    @Published var mustRenew = false
    @Published var hasTouch: Bool
    /// Tên các mục đang chờ hỏi "mã hoá hay chỉ ẩn".
    @Published var pending: [String] = []

    let playback = Playback()
    private var posters: [String: NSImage] = [:]
    private var lastUse = Date.now
    /// Số lần được yêu cầu khoá, để việc đang chạy nền biết là phải khoá lại khi xong.
    private var locks = 0
    private var watchers: [Any] = []
    /// File giải mã tạm để kéo ra ngoài; xoá khi khoá và khi mở lại app.
    static let temp = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-vault")

    init(root: URL) {
        vault = Vault(root: root)
        state = vault.exists ? .locked : .none
        hasTouch = vault.hasTouch
        try? FileManager.default.removeItem(at: Self.temp)
        watch()
    }

    // MARK: Tự khoá

    static var minutes: Int { UserDefaults.standard.object(forKey: "vaultMinutes") as? Int ?? 5 }

    private func watch() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            watchers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.lock() } })
        }
        watchers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        })
        watchers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        })
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.lastUse = .now }
            return event
        }) { watchers.append(m) }
        watchers.append(Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .open, !self.working else { return }
                // Đang xem video thì chưa tính là bỏ máy
                if self.playback.player?.timeControlStatus == .playing, NSApp.isActive { self.lastUse = .now }
                if Date.now.timeIntervalSince(self.lastUse) > Double(Self.minutes) * 60 { self.lock() }
            }
        })
    }

    func lock() {
        // Đang mở dở thì chưa có gì để khoá, nhưng phải nhớ: mở xong là khoá ngay
        locks += 1
        if state == .open { close() }
    }

    private func close() {
        vault.lock()
        detail = nil
        entries = []
        posters = [:]
        pending = []
        code = nil
        mustRenew = false
        error = ""
        try? FileManager.default.removeItem(at: Self.temp)
        state = vault.exists ? .locked : .none
    }

    // MARK: Mở

    private var fails: Int {
        get { UserDefaults.standard.integer(forKey: "vaultFails") }
        set { UserDefaults.standard.set(newValue, forKey: "vaultFails") }
    }
    private var failedAt: Double {
        get { UserDefaults.standard.double(forKey: "vaultFailedAt") }
        set { UserDefaults.standard.set(newValue, forKey: "vaultFailedAt") }
    }

    /// Làm ở luồng nền (tạo khoá từ mật khẩu cố tình tốn thời gian). `counts`: sai thì tính vào số lần dò.
    private func attempt(counts: Bool = false, _ work: @escaping @Sendable (Vault) throws -> Void, then: (() -> Void)? = nil) {
        guard !working else { return }
        if counts {
            let left = Vault.wait(after: fails) - (Date.now.timeIntervalSince1970 - failedAt)
            if left > 0 { error = String(localized: "Sai nhiều lần, đợi \(Int(left.rounded(.up))) giây rồi thử lại."); return }
        }
        working = true
        error = ""
        let vault = vault, before = locks
        Task {
            let problem: String? = await Task.detached {
                do { try work(vault); return nil } catch { return error.localizedDescription }
            }.value
            working = false
            lastUse = .now
            hasTouch = vault.hasTouch
            if let problem {
                error = problem
                if counts { fails += 1; failedAt = Date.now.timeIntervalSince1970 }
            } else {
                if counts { fails = 0 }
                then?()
            }
            if locks != before {
                close()
                error = problem ?? ""
            } else { sync() }
        }
    }

    private func sync() {
        hasTouch = vault.hasTouch
        state = !vault.exists ? .none : vault.isOpen ? .open : .locked
        entries = vault.entries.sorted { ($0.main?.date ?? .distantPast) > ($1.main?.date ?? .distantPast) }
    }

    func create(_ password: String, touch: Bool) {
        guard !working else { return }
        working = true
        error = ""
        let vault = vault, before = locks
        Task {
            let result = await Task.detached { Result { try vault.create(password: password) } }.value
            var note = ""
            if touch, case .success = result { do { try vault.enableTouch() } catch { note = error.localizedDescription } }
            working = false
            lastUse = .now
            hasTouch = vault.hasTouch
            switch result {
            case .success(let made): code = made; error = note
            case .failure(let e): error = e.localizedDescription
            }
            if locks != before {
                let made = code != nil
                close()
                if made { error = String(localized: "Khu ẩn đã khoá trước khi kịp hiện mã khôi phục. Mở lại rồi tạo mã mới.") }
            } else { sync() }
        }
    }
    func open(password: String) { attempt(counts: true) { try $0.open(password: password) } }
    func open(recovery: String) { attempt(counts: true, { try $0.open(recovery: recovery) }) { self.mustRenew = true } }
    func openWithTouch() {
        let reason = String(localized: "mở khu ẩn")
        attempt { try $0.openWithTouch(reason: reason) }
    }
    func setTouch(_ on: Bool) { attempt { on ? try $0.enableTouch() : try $0.disableTouch() } }
    func setPassword(old: String?, new: String, done: @escaping () -> Void) {
        attempt(counts: old != nil, { vault in
            if let old, !vault.check(password: old) { throw AppError(String(localized: "Sai mật khẩu.")) }
            try vault.setPassword(new)
        }, then: { self.mustRenew = false; done() })
    }
    func renewCode() {
        guard !working else { return }
        do { code = try vault.renewRecovery() } catch { self.error = error.localizedDescription }
    }

    func reloaded() { sync() }

    // MARK: Xem

    func plain(_ entry: Vault.Entry, _ file: Vault.File) async -> Data? {
        let vault = vault
        return await Task.detached(priority: .userInitiated) { try? vault.data(entry, file) }.value
    }

    func poster(_ entry: Vault.Entry) async -> NSImage? {
        if let p = posters[entry.id] { return p }
        guard let file = entry.main, let data = await plain(entry, file) else { return nil }
        let frame: CGImage? = if file.kind == .gif {
            await Task.detached { CGImageSourceCreateWithData(data as CFData, nil).flatMap { Posters.gifFrame($0) } }.value
        } else {
            await Posters.frame(MemoryVideo.asset(data), name: "")
        }
        guard let frame, state == .open else { return nil }
        let made = NSImage(cgImage: frame, size: .zero)
        posters[entry.id] = made
        return made
    }

    /// File thường nằm tạm để kéo sang app khác.
    func export(_ entry: Vault.Entry) -> URL? {
        guard let file = entry.main, let data = try? vault.data(entry, file) else { return nil }
        let folder = Self.temp.appendingPathComponent(entry.id)
        let url = folder.appendingPathComponent("\(entry.name).\(file.kind.ext)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url)
            return url
        } catch { self.error = error.localizedDescription; return nil }
    }

    func step(_ by: Int) {
        guard let d = detail, let i = entries.firstIndex(where: { $0.id == d.id }), entries.indices.contains(i + by) else { return }
        detail = entries[i + by]
    }

    func key(_ event: NSEvent) -> Bool {
        guard detail != nil, !(NSApp.keyWindow?.firstResponder is NSText) else { return false }
        switch event.keyCode {
        case 53: detail = nil
        case 123: step(-1)
        case 124: step(1)
        case 49: if detail?.main?.kind == .mp4 { playback.toggle() } else { detail = nil }
        default: return false
        }
        return true
    }
}

// MARK: Phát video từ bộ nhớ

/// Đưa video đã giải mã cho trình phát mà không ghi ra ổ đĩa.
final class MemoryVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let data: Data
    nonisolated(unsafe) private static var tie: UInt8 = 0

    private init(_ data: Data) { self.data = data }

    static func asset(_ data: Data) -> AVURLAsset {
        let asset = AVURLAsset(url: URL(string: "gifcat-memory://video/\(UUID().uuidString).mp4")!)
        let source = MemoryVideo(data)
        asset.resourceLoader.setDelegate(source, queue: DispatchQueue(label: "gifcat.memory-video"))
        objc_setAssociatedObject(asset, &tie, source, .OBJC_ASSOCIATION_RETAIN) // trình phát chỉ giữ tham chiếu yếu
        return asset
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = UTType.mpeg4Movie.identifier
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        if let want = request.dataRequest {
            let from = min(Int(want.currentOffset), data.count)
            let to = want.requestsAllDataToEndOfResource ? data.count : min(Int(want.requestedOffset) + want.requestedLength, data.count)
            if from < to { want.respond(with: data.subdata(in: from..<to)) }
        }
        request.finishLoading()
        return true
    }
}

// MARK: Chuyển vào / đưa ra

extension Model {
    /// Xin chuyển vào khu ẩn. Chưa có hoặc đang khoá thì mở màn khu ẩn trước, mở xong mới hỏi.
    func askHide(_ names: [String]) {
        guard !busy, !names.isEmpty else { return }
        vault.pending = names
        if vault.state != .open {
            detail = nil
            section = .vault
            status = String(localized: "Mở khu ẩn trước, rồi chọn cách cất \(names.count) mục.")
        }
    }

    func hide(encrypt: Bool) {
        let names = vault.pending
        vault.pending = []
        guard !busy, vault.state == .open, !names.isEmpty else { return }
        busy = true
        detail = nil
        clearSelection()
        multi = false
        let core = vault.vault
        vault.working = true
        Task {
            var done = 0, error: String?
            for name in names {
                status = String(localized: "Đang chuyển vào khu ẩn \(done + 1)/\(names.count)…")
                let old = (gifs + videos).filter { $0.name == name }
                let tags = store.categories(of: name), emoji = emojiByName[name], marks = store.marks(name)
                do {
                    _ = try await Task.detached { try core.hide(name, encrypt: encrypt, categories: tags, emoji: emoji, marks: marks) }.value
                } catch let e {
                    error = e.localizedDescription
                    // Đã cất xong mà chỉ kẹt bước xoá bản gốc thì vẫn dọn sổ
                    if !core.entries.contains(where: { $0.name == name }) { continue }
                }
                done += 1
                store.forget(name)
                setEmoji("", for: name)
                for i in old { Posters.forget(i); GifCache.forget(i.url) }
            }
            vault.working = false
            busy = false
            reload()
            vault.reloaded()
            status = error.map { String(localized: "Có lỗi: \($0)") } ?? String(localized: "Đã chuyển \(done) mục vào khu ẩn.")
        }
    }

    func unhide(_ entries: [Vault.Entry]) {
        guard !busy, vault.state == .open, !entries.isEmpty else { return }
        busy = true
        vault.detail = nil
        vault.working = true
        let core = vault.vault
        Task {
            var done = 0, error: String?
            for e in entries {
                do {
                    let name = try await Task.detached { try core.restore(e) }.value
                    store.restore(name, categories: e.categories, marks: e.marks)
                    if let emoji = e.emoji { setEmoji(emoji, for: name) }
                    done += 1
                } catch let e { error = e.localizedDescription }
            }
            vault.working = false
            busy = false
            reload()
            vault.reloaded()
            vault.error = error ?? ""
            status = error.map { String(localized: "Có lỗi: \($0)") } ?? String(localized: "Đã đưa \(done) mục về thư viện.")
        }
    }
}

/// Hộp hỏi cách cất, đặt ở cửa sổ chính.
struct HideDialog: ViewModifier {
    @ObservedObject var m: Model
    @ObservedObject var vault: VaultSession

    func body(content: Content) -> some View {
        content.background {
            Color.clear.alert(String(localized: "Chuyển \(vault.pending.count) mục vào khu ẩn?"),
                              isPresented: Binding(get: { vault.state == .open && !vault.pending.isEmpty && vault.code == nil && !vault.mustRenew },
                                                   set: { if !$0 { vault.pending = [] } })) {
                Button("Mã hoá") { m.hide(encrypt: true) }.keyboardShortcut(.defaultAction)
                Button("Chỉ ẩn trong app") { m.hide(encrypt: false) }
                Button("Huỷ", role: .cancel) { vault.pending = [] }
            } message: {
                Text("Gồm GIF, video gốc, sticker và ảnh gốc cùng tên.\n\nMã hoá: mở bằng Finder cũng không xem được. Bản thường bị xoá hẳn, không vào Thùng rác. Mất cả mật khẩu lẫn mã khôi phục là mất file.\n\nChỉ ẩn: file để nguyên trong thư mục .hidden, ai biết chỗ vẫn mở được.\n\nBản cũ trong Time Machine và sticker đã đẩy lên Telegram không bị ảnh hưởng.")
            }
        }
    }
}

// MARK: Màn khu ẩn

struct VaultView: View {
    @ObservedObject var m: Model
    @ObservedObject var vault: VaultSession
    @AppStorage("vaultMinutes") private var minutes = 5
    @State private var multi = false
    @State private var picked: Set<String> = []
    @State private var deleting: [Vault.Entry] = []
    @State private var changing = false

    var body: some View {
        Group {
            switch vault.state {
            case .none: center { VaultSetup(vault: vault).shake(on: vault.error) }.entrance()
            case .locked: center { VaultUnlock(vault: vault).shake(on: vault.error) }.entrance()
            case .open: library.entrance()
            }
        }
        .overlay {
            ZStack {
                if vault.detail != nil {
                    Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { vault.detail = nil }.transition(.opacity)
                }
                if let e = vault.detail { viewer(e).transition(Motion.pop()) }
            }
            .animation(Motion.open, value: vault.detail != nil)
        }
        .sheet(isPresented: Binding(get: { vault.code != nil }, set: { _ in })) {
            RecoverySheet(code: vault.code ?? "") { vault.code = nil }
        }
        .sheet(isPresented: Binding(get: { changing || vault.mustRenew }, set: { if !$0 { changing = false } })) {
            PasswordSheet(vault: vault, needsOld: !vault.mustRenew) { changing = false }
        }
        .alert(String(localized: "Xoá hẳn \(deleting.count) mục?"), isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })) {
            Button("Xoá hẳn", role: .destructive) {
                for e in deleting { do { try vault.vault.delete(e) } catch { vault.error = error.localizedDescription } }
                deleting = []
                vault.detail = nil
                picked = []
                vault.reloaded()
            }
            Button("Huỷ", role: .cancel) { deleting = [] }
        } message: { Text("File trong khu ẩn không qua Thùng rác nên không lấy lại được.") }
        .onChange(of: vault.state) { multi = false; picked = []; deleting = []; changing = false }
    }

    private func center(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollPage(title: Section.vault.title, actions: {}) {
            content().frame(maxWidth: 460, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder)
    }

    private var chosen: [Vault.Entry] { vault.entries.filter { picked.contains($0.id) } }

    private var library: some View {
        ScrollPage(title: Section.vault.title) {
            Button { multi.toggle(); picked = [] } label: {
                Label(multi ? String(localized: "Xong") : String(localized: "Chọn nhiều"), systemImage: multi ? "checkmark.circle.fill" : "checklist").labelStyle(.iconOnly)
            }
            .buttonStyle(.glass)
            .tip(multi ? String(localized: "Xong") : String(localized: "Chọn nhiều"), .bottom)
            Menu {
                Button("Đổi mật khẩu…") { changing = true }
                Button("Tạo mã khôi phục mới…") { vault.renewCode() }
                if Vault.canTouch {
                    Toggle("Mở bằng Touch ID", isOn: Binding(get: { vault.hasTouch }, set: { vault.setTouch($0) }))
                }
                Picker("Tự khoá sau", selection: $minutes) {
                    ForEach([1, 5, 15, 30], id: \.self) { Text("\($0) phút").tag($0) }
                }
            } label: { Image(systemName: "slider.horizontal.3") }
            .fixedSize()
            .tip(String(localized: "Tuỳ chọn"), .bottom)
            Button { vault.lock() } label: { Label("Khoá", systemImage: "lock.fill") }
                .buttonStyle(.glassProminent)
                .tip(String(localized: "Khoá khu ẩn") + "  (⇧⌘L)", .bottom)
        } content: {
            HStack(spacing: 6) {
                if vault.working { ProgressView().controlSize(.small) }
                Text(vault.error.isEmpty ? String(localized: "Tự khoá sau \(minutes) phút không dùng, khi máy ngủ hoặc khoá màn hình.") : vault.error)
                    .foregroundStyle(vault.error.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                Spacer()
                Text("\(vault.entries.count) mục").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
            if vault.entries.isEmpty {
                ContentUnavailableView("Khu ẩn đang trống", systemImage: "lock.square",
                                       description: Text("Bấm chuột phải vào ảnh hoặc video rồi chọn Chuyển vào khu ẩn."))
                    .padding(.top, 60)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(vault.entries) { e in
                    VaultCard(vault: vault, entry: e, multi: multi, picked: picked.contains(e.id))
                        .onTapGesture {
                            if multi { picked.formSymmetricDifference([e.id]) } else { m.endTyping(); vault.detail = e }
                        }
                        .onDrag { vault.export(e).map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider() }
                        .contextMenu {
                            let targets = picked.contains(e.id) ? chosen : [e]
                            Button { vault.detail = e } label: { Label("Xem lớn", systemImage: "eye") }
                            Button { m.unhide(targets) } label: { Label("Đưa về thư viện", systemImage: "arrow.uturn.backward") }.disabled(m.busy)
                            Divider()
                            Button(role: .destructive) { deleting = targets } label: { Label("Xoá hẳn…", systemImage: "trash") }.disabled(m.busy)
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) { if multi {
                HStack(spacing: 10) {
                    Text("\(chosen.count)").font(.title3.weight(.semibold)).monospacedDigit().padding(.horizontal, 6)
                    Button("Chọn tất cả") { picked = Set(vault.entries.map(\.id)) }
                    Group {
                        Button("Đưa về thư viện") { m.unhide(chosen); picked = [] }
                        Button("Xoá hẳn…") { deleting = chosen }
                    }
                    .disabled(chosen.isEmpty || m.busy)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(10)
                .glassEffect()
                .padding(.bottom, 14)
                .transition(Motion.slide(.bottom))
            } }
            .frame(maxWidth: .infinity)
            .animation(Motion.open, value: multi)
        }
    }

    private func viewer(_ e: Vault.Entry) -> some View {
            HStack(spacing: 0) {
                ZStack { VaultMedia(vault: vault, entry: e).id(e.id).transition(.opacity) }
                    .animation(Motion.quick, value: e.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .overlay(alignment: .leading) { arrow(-1, "chevron.left", e) }
                    .overlay(alignment: .trailing) { arrow(1, "chevron.right", e) }
                VStack(spacing: 10) {
                    OverlayButton(icon: "xmark", size: 34) { vault.detail = nil }.tip(String(localized: "Đóng (Esc)"), .leading)
                    OverlayButton(icon: "arrow.uturn.backward", size: 34) { m.unhide([e]) }.tip(String(localized: "Đưa về thư viện"), .leading).disabled(m.busy)
                    Image(systemName: "hand.draw").frame(width: 34, height: 34).hud(in: Circle())
                        .onDrag { vault.export(e).map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider() }
                        .tip(String(localized: "Giữ và kéo file này ra ngoài"), .leading)
                    Spacer()
                    OverlayButton(icon: "trash", size: 34) { deleting = [e] }.tip(String(localized: "Xoá hẳn…"), .leading).disabled(m.busy)
                }
                .padding(9)
                .zIndex(1)
            }
            .background(Color(light: 0xf1f2f4, dark: 0x1d1e22))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .shadow(radius: 30)
            .padding(24)
    }

    private func arrow(_ by: Int, _ icon: String, _ e: Vault.Entry) -> some View {
        let i = vault.entries.firstIndex { $0.id == e.id } ?? 0
        let can = vault.entries.indices.contains(i + by)
        return OverlayButton(icon: icon, size: 40) { vault.step(by) }.opacity(can ? 1 : 0.25).disabled(!can).padding(12)
    }
}

private struct VaultCard: View {
    let vault: VaultSession
    let entry: Vault.Entry
    let multi: Bool
    let picked: Bool
    @State private var image: NSImage?
    @State private var hover = false

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    if let image { Image(nsImage: image).resizable().scaledToFill().transition(.opacity) }
                    else { Color.primary.opacity(0.08).overlay { Image(systemName: "photo").foregroundStyle(.secondary) } }
                    if hover { VaultMedia(vault: vault, entry: entry, peek: true) }
                }
                .scaleEffect(hover && !Motion.reduced ? 1.06 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)
            .overlay(alignment: .bottomLeading) {
                Image(systemName: entry.encrypted ? "lock.fill" : "eye.slash")
                    .font(.caption2.weight(.medium)).padding(.horizontal, 7).padding(.vertical, 4).hud().padding(6)
            }
            .overlay(alignment: .bottomTrailing) {
                if entry.main?.kind == .mp4 { Image(systemName: "play.fill").font(.caption2).padding(6).hud(in: Circle()).padding(6) }
            }
            .overlay(alignment: .topLeading) {
                if multi {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title3)
                        .symbolRenderingMode(.palette).foregroundStyle(.white, Color.smoke).iconSwap(picked).shadow(radius: 2).padding(7)
                        .transition(Motion.pop(.topLeading))
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(picked ? Color.ring : .primary.opacity(0.1), lineWidth: picked ? 3 : 1) }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .help((entry.encrypted ? String(localized: "Đã mã hoá") : String(localized: "Chỉ ẩn trong app")) + " · \(entry.name) · \(byteText(entry.size))")
            .scaleEffect(Motion.reduced ? 1 : multi && picked ? 0.94 : hover ? 1.02 : 1)
            .zIndex(hover ? 1 : 0)
            .animation(Motion.quick, value: hover)
            .animation(Motion.quick, value: picked)
            .animation(Motion.quick, value: multi)
            .onHover { hover = $0 }
            .task(id: entry.id) {
                let made = await vault.poster(entry)
                withAnimation(Motion.quick) { image = made }
            }
    }
}

/// GIF hoặc video của một mục, giải mã trong bộ nhớ.
private struct VaultMedia: View {
    let vault: VaultSession
    let entry: Vault.Entry
    var peek = false
    @State private var gif: NSImage?
    @State private var video: AVURLAsset?
    @State private var broken = false

    var body: some View {
        Group {
            if let gif { MemoryGif(image: gif).aspectRatio(gif.size, contentMode: peek ? .fill : .fit) }
            else if let video {
                if peek { VideoPeek(asset: video) } else { VideoPlayerBox(asset: video, playback: vault.playback) }
            }
            else if broken && !peek { Label("Không mở được file này.", systemImage: "exclamationmark.triangle").foregroundStyle(.white) }
            else if !peek { ProgressView() }
        }
        .task(id: entry.id) {
            guard let file = entry.main, let data = await vault.plain(entry, file) else { broken = true; return }
            if file.kind == .gif { gif = NSImage(data: data); broken = gif == nil } else { video = MemoryVideo.asset(data) }
        }
    }
}

private struct MemoryGif: NSViewRepresentable {
    let image: NSImage
    func makeNSView(context: Context) -> NSImageView {
        let v = PassiveImageView()
        v.imageScaling = .scaleProportionallyUpOrDown
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.image = image
        v.animates = true
        return v
    }
    func updateNSView(_ v: NSImageView, context: Context) {}
}

// MARK: Đặt và mở khoá

private struct VaultSetup: View {
    @ObservedObject var vault: VaultSession
    @State private var one = ""
    @State private var two = ""
    @State private var touch = Vault.canTouch

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Tạo khu ẩn", systemImage: "lock.square").font(.headline)
            Text("Ảnh và video chuyển vào đây chỉ mở được bằng mật khẩu. Đặt mật khẩu ít nhất \(Vault.shortest) ký tự.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Mật khẩu", text: $one)
            SecureField("Nhập lại mật khẩu", text: $two).onSubmit(create)
            if Vault.canTouch { Toggle("Mở bằng Touch ID", isOn: $touch).toggleStyle(.switch) }
            if !two.isEmpty && one != two { Text("Hai lần nhập chưa giống nhau.").font(.callout).foregroundStyle(.orange) }
            if !vault.error.isEmpty { Text(vault.error).foregroundStyle(.red) }
            HStack {
                Button("Tạo khu ẩn", action: create).buttonStyle(.glassProminent).disabled(!ready)
                if vault.working { ProgressView().controlSize(.small) }
            }
        }
        .card()
    }

    private var ready: Bool { one.count >= Vault.shortest && one == two && !vault.working }
    private func create() {
        guard ready else { return }
        vault.create(one, touch: touch && Vault.canTouch)
        one = ""; two = ""
    }
}

private struct VaultUnlock: View {
    @ObservedObject var vault: VaultSession
    @State private var password = ""
    @State private var recovery = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Khu ẩn đang khoá", systemImage: "lock.fill").font(.headline)
            if recovery {
                TextField("Mã khôi phục", text: $password).font(.body.monospaced()).focused($focused).onSubmit(open)
            } else {
                SecureField("Mật khẩu", text: $password).focused($focused).onSubmit(open)
            }
            if !vault.error.isEmpty { Text(vault.error).foregroundStyle(.red) }
            HStack(spacing: 10) {
                Button("Mở", action: open).buttonStyle(.glassProminent).disabled(password.isEmpty || vault.working)
                if vault.hasTouch {
                    Button { vault.openWithTouch() } label: { Label("Touch ID", systemImage: "touchid") }.buttonStyle(.glass).disabled(vault.working)
                }
                if vault.working { ProgressView().controlSize(.small) }
                Spacer()
                Button(recovery ? String(localized: "Dùng mật khẩu") : String(localized: "Quên mật khẩu?")) { recovery.toggle(); password = ""; vault.error = "" }
                    .buttonStyle(.link)
            }
        }
        .card()
        .onAppear { focused = true }
    }

    private func open() {
        guard !password.isEmpty else { return }
        recovery ? vault.open(recovery: password) : vault.open(password: password)
        password = ""
    }
}

private struct RecoverySheet: View {
    let code: String
    let done: () -> Void
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Lưu mã khôi phục", systemImage: "key.fill").font(.title3.bold())
            Text("Quên mật khẩu thì chỉ mã này mở được khu ẩn. App không giữ mã và chỉ hiện một lần này. Hãy chép vào chỗ an toàn, đừng để chung trong máy.")
                .fixedSize(horizontal: false, vertical: true)
            Text(code).font(.title3.monospaced().bold()).textSelection(.enabled)
                .frame(maxWidth: .infinity).padding(12)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Toggle("Tôi đã lưu mã này", isOn: $saved)
            HStack {
                Button("Chép mã") {
                    NSPasteboard.general.clearContents()
                    // Để các app lưu lịch sử clipboard bỏ qua
                    NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
                    NSPasteboard.general.setString(code, forType: .string)
                }
                Spacer()
                Button("Xong", action: done).buttonStyle(.glassProminent).disabled(!saved)
            }
        }
        .padding(22)
        .frame(width: 500)
        .interactiveDismissDisabled()
    }
}

private struct PasswordSheet: View {
    @ObservedObject var vault: VaultSession
    let needsOld: Bool
    let close: () -> Void
    @State private var old = ""
    @State private var one = ""
    @State private var two = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(needsOld ? String(localized: "Đổi mật khẩu") : String(localized: "Đặt mật khẩu mới")).font(.title3.bold())
            if needsOld { SecureField("Mật khẩu đang dùng", text: $old) }
            SecureField("Mật khẩu mới", text: $one)
            SecureField("Nhập lại mật khẩu", text: $two)
            Text("Ít nhất \(Vault.shortest) ký tự.").font(.callout).foregroundStyle(.secondary)
            if !vault.error.isEmpty { Text(vault.error).foregroundStyle(.red) }
            HStack {
                if needsOld { Button("Huỷ", action: close).keyboardShortcut(.cancelAction) }
                Spacer()
                if vault.working { ProgressView().controlSize(.small) }
                Button("Lưu") { vault.setPassword(old: needsOld ? old : nil, new: one, done: close) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(one.count < Vault.shortest || one != two || vault.working || (needsOld && old.isEmpty))
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 380)
        .interactiveDismissDisabled(!needsOld)
    }
}
