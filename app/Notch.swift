// Khung thả nhanh ở tai thỏ, và nội dung dùng chung với biểu tượng menu bar.
import SwiftUI
import AppKit

/// Ô dán link, tiến độ, vài GIF gần đây. Không bao giờ đụng tới khu ẩn.
struct QuickPanel: View {
    @ObservedObject var m: Model
    @State private var text = ""
    var typing: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField("Dán link bài X, video hoặc ảnh", text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(send)
                    .onChange(of: text) { typing(!text.isEmpty) }
                Button("Dán") { m.pasteClipboard(quietly: true) }.buttonStyle(.glass)
                Button(action: send) { Image(systemName: "arrow.down.circle.fill") }
                    .buttonStyle(.plain).disabled(text.isEmpty).accessibilityLabel("Tải về")
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 6) {
                if m.busy { ProgressView().controlSize(.small) }
                Text(m.status).lineLimit(1).truncationMode(.tail).help(m.status)
                Spacer(minLength: 4)
                CancelButton(m: m)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            JobRows(m: m, list: m.jobs, limit: 3)
            HStack(spacing: 8) {
                ForEach(m.recent) { item in
                    PosterView(item: item)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                        .onDrag { NSItemProvider(object: item.url as NSURL) }
                        .help(item.name)
                }
                Spacer(minLength: 0)
                Button { m.openMain?() } label: { Label("Mở GifCat", systemImage: "macwindow").labelStyle(.iconOnly) }
                    .buttonStyle(.glass)
                    .help("Mở GifCat")
            }
        }
    }

    private func send() {
        guard !text.isEmpty else { return }
        m.enqueueLinks([text])
        text = ""
    }
}

struct MenuBarPanel: View {
    @ObservedObject var m: Model
    @ObservedObject var vault: VaultSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            QuickPanel(m: m)
            Divider()
            HStack {
                if vault.state == .open { Button("Khoá khu ẩn") { vault.lock() } }
                Spacer()
                Button("Thoát GifCat") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 440)
    }
}

// MARK: Tai thỏ

@MainActor
final class Notch: ObservableObject {
    @Published var open = false
    private unowned let m: Model
    private var panel: NSPanel?
    @Published private var home = NSRect.zero
    private var shrinking: Task<Void, Never>?
    /// Cỡ của hình đen lúc này.
    var shape: CGSize { open ? Self.size : home.size }
    private var closing: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    /// Đang gõ dở thì đừng tự thu lại.
    var typing = false
    static let size = NSSize(width: 480, height: 270)

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame } // cho nằm đè thanh menu
    }

    init(_ m: Model) {
        self.m = m
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    static var available: Bool { NSScreen.screens.contains { spot($0) != nil } }

    /// Vùng tai thỏ, nằm giữa hai phần còn lại của thanh menu.
    private static func spot(_ screen: NSScreen) -> NSRect? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else { return nil }
        return NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top, width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }

    func update() {
        let on = UserDefaults.standard.object(forKey: "notch") as? Bool ?? true
        guard on, let spot = NSScreen.screens.lazy.compactMap(Self.spot).first else {
            panel?.orderOut(nil)
            panel = nil
            open = false
            return
        }
        home = spot
        if panel == nil {
            let p = Panel(contentRect: spot, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.animationBehavior = .none
            let host = NSHostingView(rootView: NotchView(m: m, notch: self))
            host.sizingOptions = []
            p.contentView = host
            panel = p
        }
        place()
        panel?.orderFrontRegardless()
    }

    private func place() {
        let size = shape
        panel?.setFrame(NSRect(x: home.midX - size.width / 2, y: home.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    func hover(_ inside: Bool) {
        if inside {
            closing?.cancel()
            guard !open else { return }
            // Lướt ngang qua thì không bung
            opening?.cancel()
            opening = Task { try? await Task.sleep(for: .milliseconds(140)); if !Task.isCancelled { show() } }
        } else {
            opening?.cancel()
            closing?.cancel()
            closing = Task {
                try? await Task.sleep(for: .milliseconds(450))
                // Đang kéo GIF ra thì cửa sổ vẫn phải còn
                while !Task.isCancelled && (typing || NSEvent.pressedMouseButtons != 0) { try? await Task.sleep(for: .milliseconds(200)) }
                if !Task.isCancelled { hide() }
            }
        }
    }

    func show() {
        guard !open else { return }
        shrinking?.cancel()
        // Cửa sổ rộng sẵn (phần dư trong suốt), rồi hình đen mới bung ra trong đó
        panel?.setFrame(NSRect(x: home.midX - Self.size.width / 2, y: home.maxY - Self.size.height, width: Self.size.width, height: Self.size.height), display: true)
        open = true
    }
    func hide() {
        guard open else { return }
        typing = false
        open = false
        if panel?.isKeyWindow == true { panel?.resignKey() }
        shrinking?.cancel()
        shrinking = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled && !open { place() }
        }
    }
}

private struct NotchView: View {
    @ObservedObject var m: Model
    @ObservedObject var notch: Notch
    @State private var aimed = false

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: notch.open ? 26 : 10, bottomTrailingRadius: notch.open ? 26 : 10)
        ZStack(alignment: .top) {
            // Đen đặc: trùng màu tai thỏ, và để macOS không coi là vùng trong suốt mà bỏ qua chuột
            shape.fill(.black)
            if notch.open {
                QuickPanel(m: m) { notch.typing = $0 }
                    .padding(.horizontal, 22)
                    .padding(.top, 46)
                    .overlay {
                        if aimed {
                            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [6]))
                                .padding(.top, 40).padding(.horizontal, 12)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: Notch.size.width, height: Notch.size.height, alignment: .top)
                    .transition(.opacity)
            }
        }
        .frame(width: notch.shape.width, height: notch.shape.height, alignment: .top)
        .clipShape(shape)
        .contentShape(Rectangle())
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .onHover { notch.hover($0) }
        .onExitCommand { notch.hide() }
        .dropDestination(for: URL.self) { urls, _ in
            m.addQuietly(urls)
            return true
        } isTargeted: { aimed = $0; notch.hover($0) }
        .animation(Motion.reduced ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.86), value: notch.open)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }
}

/// Đóng cửa sổ chính thì app vẫn chạy, miễn là còn chỗ khác để mở lại.
final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated(unsafe) static weak var model: Model?

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        let on = { UserDefaults.standard.object(forKey: $0) as? Bool ?? true }
        return !on("menuBar") && !(on("notch") && Notch.available)
    }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Khung tai thỏ cũng tính là cửa sổ, nên tự xem cửa sổ chính còn không
        if Self.model?.window?.isVisible != true { Self.model?.openMain?() }
        return true
    }
}
