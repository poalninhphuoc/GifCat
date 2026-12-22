// Ảnh bìa, phát thử video và kéo nhiều file: phần dùng chung cho lưới GIF lẫn lưới video.
import SwiftUI
import AppKit
import AVKit
import CryptoKit
import ImageIO
import OSLog

/// Đuôi video nhận vào. Khác mp4 thì đổi sang mp4 trước khi cất.
let videoExts: Set<String> = ["mp4", "mov", "m4v", "webm"]

// MARK: Ảnh bìa

/// Làm ảnh bìa ở luồng nền, mỗi lúc chỉ vài cái; giữ trong bộ nhớ và ~/Library/Caches.
actor Posters {
    static let shared = Posters()
    static let side: CGFloat = 440
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.gitcat").appendingPathComponent("posters")

    nonisolated(unsafe) private static let memory: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()
    nonisolated(unsafe) private static let lengths = NSCache<NSString, NSNumber>()
    private static let log = Logger(subsystem: "local.gitcat", category: "poster")

    private var running = 0
    private var line: [CheckedContinuation<Void, Never>] = []

    private static func key(_ item: Item) -> NSString {
        "\(item.url.path)|\(item.size)|\(item.date.timeIntervalSince1970)" as NSString
    }
    private static func file(_ item: Item) -> URL {
        let hash = SHA256.hash(data: Data((key(item) as String).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(hash + ".png")
    }

    nonisolated static func cached(_ item: Item) -> NSImage? { memory.object(forKey: key(item)) }
    nonisolated static func cachedLength(_ item: Item) -> Double? { lengths.object(forKey: key(item))?.doubleValue }

    /// Xoá dấu vết ảnh bìa của một file (khi chuyển vào khu ẩn).
    nonisolated static func forget(_ item: Item) {
        memory.removeObject(forKey: key(item))
        lengths.removeObject(forKey: key(item))
        try? FileManager.default.removeItem(at: file(item))
    }

    nonisolated static func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    func image(_ item: Item) async -> NSImage? {
        if let hit = Self.cached(item) { return hit }
        await enter()
        defer { leave() }
        if Task.isCancelled { return nil }
        if let hit = Self.cached(item) { return hit }
        let file = Self.file(item)
        if let saved = NSImage(contentsOf: file) {
            Self.memory.setObject(saved, forKey: Self.key(item))
            return saved
        }
        guard let frame = item.isVideo ? await Self.frame(AVURLAsset(url: item.url), name: item.name) : Self.gifFrame(item.url) else { return nil }
        let made = NSImage(cgImage: frame, size: .zero)
        Self.memory.setObject(made, forKey: Self.key(item))
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) { try? png.write(to: file, options: .atomic) }
        return made
    }

    func length(_ item: Item) async -> Double? {
        if let hit = Self.cachedLength(item) { return hit }
        guard let time = try? await AVURLAsset(url: item.url).load(.duration).seconds, time.isFinite else { return nil }
        Self.lengths.setObject(time as NSNumber, forKey: Self.key(item))
        return time
    }

    private func enter() async {
        if running < 4 { running += 1; return }
        await withCheckedContinuation { line.append($0) } // chỗ được nhường thẳng, không trừ rồi cộng lại
    }
    private func leave() {
        if line.isEmpty { running -= 1 } else { line.removeFirst().resume() }
    }

    static func gifFrame(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return gifFrame(source)
    }
    static func gifFrame(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    /// Mốc đầu không lấy được thì thử mốc khác; lỗi hết thì ghi lại để còn tra.
    static func frame(_ asset: AVAsset, name: String) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        for second in [0, 0.5, 1.5] {
            do { return try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image }
            catch { log.error("Không lấy được ảnh bìa ở giây \(second): \(error.localizedDescription, privacy: .public)") }
        }
        return nil
    }
}

struct PosterView: View {
    let item: Item
    @State private var image: NSImage?

    init(item: Item) {
        self.item = item
        _image = State(initialValue: Posters.cached(item))
    }

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill().transition(.opacity) }
            else {
                Color.primary.opacity(0.08)
                Image(systemName: item.isVideo ? "film" : "photo").foregroundStyle(.secondary)
            }
        }
        .task(id: item) {
            if let hit = Posters.cached(item) { image = hit; return }
            let made = await Posters.shared.image(item)
            withAnimation(Motion.quick) { image = made }
        }
    }
}

func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// Thời lượng video, góc thẻ.
struct LengthTag: View {
    let item: Item
    @State private var length: Double?
    var body: some View {
        // ZStack chứ không phải Group: khối rỗng thì .task không chạy
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if let length {
                Text(clock(length)).font(.caption2.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 3).hud()
            }
        }
        .task(id: item) { length = await Posters.shared.length(item) }
    }
}

// MARK: Phát video

/// Phát thử trong thẻ khi rê chuột: không tiếng, lặp lại, không giành cú bấm.
struct VideoPeek: NSViewRepresentable {
    let asset: AVAsset

    final class Box: NSView {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        // Cửa sổ đóng khi chuột còn trên thẻ thì không có lúc nào chuột rời đi để dừng
        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(closing), name: NSWindow.willCloseNotification, object: window)
        }
        @objc private func closing() { player.pause() }
    }

    func makeNSView(context: Context) -> Box {
        let v = Box()
        let layer = AVPlayerLayer(player: v.player)
        layer.videoGravity = .resizeAspectFill
        v.layer = layer
        v.wantsLayer = true
        v.player.isMuted = true
        v.looper = AVPlayerLooper(player: v.player, templateItem: AVPlayerItem(asset: asset))
        v.player.play()
        return v
    }
    func updateNSView(_ v: Box, context: Context) {}
    static func dismantleNSView(_ v: Box, coordinator: ()) {
        v.looper?.disableLooping()
        v.player.pause()
        v.player.removeAllItems()
    }
}

/// Video đang mở lớn, để phím Space điều khiển được.
@MainActor
final class Playback {
    weak var player: AVPlayer?
    func toggle() {
        guard let player else { return }
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }
}

/// Trình phát đủ nút: tua, âm lượng, toàn màn hình. Hết thì phát lại.
struct VideoPlayerBox: NSViewRepresentable {
    let asset: AVAsset
    let playback: Playback

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        let player = AVQueuePlayer()
        context.coordinator.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        v.player = player
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        v.videoGravity = .resizeAspect
        v.unregisterDraggedTypes()
        // Video cũ còn đang mờ dần thì cho im ngay
        playback.player?.pause()
        playback.player = player
        player.play()
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {}
    func makeCoordinator() -> Holder { Holder() }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: Holder) {
        coordinator.looper?.disableLooping()
        v.player?.pause()
        v.player = nil
    }
    final class Holder { var looper: AVPlayerLooper? }
}

// MARK: Kéo nhiều file

/// `.onDrag` của SwiftUI chỉ mang được một file. Lớp này phủ lên thẻ đang tích để kéo cả nhóm.
struct MultiDrag: NSViewRepresentable {
    let urls: [URL]
    let click: (NSEvent.ModifierFlags) -> Void

    final class Box: NSView, NSDraggingSource {
        var urls: [URL] = []
        var click: (NSEvent.ModifierFlags) -> Void = { _ in }
        private var down: NSPoint?

        // Bấm chuột phải thì để thẻ bên dưới mở menu
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let type = NSApp.currentEvent?.type, [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(type) else { return nil }
            return super.hitTest(point)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            if down != nil { click(event.modifierFlags) }
            down = nil
        }
        override func mouseDragged(with event: NSEvent) {
            guard let from = down, hypot(event.locationInWindow.x - from.x, event.locationInWindow.y - from.y) > 4 else { return }
            down = nil
            let at = convert(event.locationInWindow, from: nil)
            let items = urls.enumerated().map { i, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let shift = CGFloat(min(i, 4)) * 5
                item.setDraggingFrame(NSRect(x: at.x - 24 + shift, y: at.y - 24 - shift, width: 48, height: 48),
                                      contents: NSWorkspace.shared.icon(forFile: url.path))
                return item
            }
            beginDraggingSession(with: items, event: event, source: self).draggingFormation = .pile
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }

    func makeNSView(context: Context) -> Box { Box() }
    func updateNSView(_ v: Box, context: Context) { v.urls = urls; v.click = click }
}

/// Cho biết cửa sổ chứa giao diện chính, để phím tắt chỉ ăn ở cửa sổ đó.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    final class Box: NSView {
        var found: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() { found(window) }
    }
    func makeNSView(context: Context) -> Box { let v = Box(); v.found = found; return v }
    func updateNSView(_ v: Box, context: Context) {}
}
