import SwiftUI
import AppKit
import AVFoundation

/// Đoạn và khung người dùng chọn cho một sticker.
struct Cut {
    var start: Double
    var length: Double
    /// "rộng:cao:x:y" tính theo điểm ảnh của video; nil là giữ nguyên khung.
    var crop: String?
}

/// Sticker Telegram dài tối đa 3s; sticker.sh cắt ở 2.95s cho chắc.
let stickerSeconds = 2.95

func videoSeconds(_ name: String) -> Double {
    let url = dir("mp4/\(name).mp4")
    guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
    return AVMovie(url: url).duration.seconds
}

private struct PlayerBox: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resize
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct TrimView: View {
    let name: String
    let done: (Cut?) -> Void

    @State private var player = AVQueuePlayer()
    @State private var looper: AVPlayerLooper?
    @State private var asset: AVURLAsset?
    @State private var duration = 0.0
    @State private var size = CGSize.zero
    @State private var frames: [NSImage] = []
    @State private var start = 0.0
    @State private var length = stickerSeconds
    @State private var square = false
    @State private var zoom = 1.0
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStart: (start: Double, length: Double)?
    @State private var dragCenter: CGPoint?

    private let box: CGFloat = 360
    private let track: CGFloat = 520
    private let shortest = 0.5

    private var url: URL { dir("mp4/\(name).mp4") }

    var body: some View {
        VStack(spacing: 14) {
            Text("Cắt đoạn và căn khung").font(.headline)
            preview.help(square ? String(localized: "Kéo hình để chọn vị trí khung") : "")
            timeline
            HStack {
                Text("Giữ **\(seconds(length))**, từ \(seconds(start)) đến \(seconds(start + length)).")
                Spacer()
                Text("Tối đa 3 s").foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .frame(width: track)
            HStack(spacing: 12) {
                Picker("Khung", selection: $square) {
                    Text("Nguyên khung").tag(false)
                    Text("Vuông").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                if square {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                    Slider(value: $zoom, in: 1...3).frame(width: 140)
                }
                Spacer()
            }
            .frame(width: track)
            HStack {
                Button("Huỷ") { done(nil) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Tạo GIF và sticker") { done(Cut(start: start, length: length, crop: crop)) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(duration == 0)
            }
            .frame(width: track)
        }
        .padding(20)
        .task { await load() }
        .onDisappear {
            player.pause()
            looper?.disableLooping()
            looper = nil
        }
    }

    private func seconds(_ t: Double) -> String { String(format: "%.1f s", t) }

    // MARK: Khung hình

    /// Ô vuông cắt ra, tính theo điểm ảnh của video, luôn nằm trong hình.
    private var window: CGRect {
        let side = min(size.width, size.height) / zoom
        let x = min(max(center.x * size.width - side / 2, 0), size.width - side)
        let y = min(max(center.y * size.height - side / 2, 0), size.height - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }

    private var crop: String? {
        guard square else { return nil }
        let w = window
        return "\(Int(w.width)):\(Int(w.height)):\(Int(w.minX)):\(Int(w.minY))"
    }

    private var preview: some View {
        let shown = square ? window : CGRect(origin: .zero, size: size)
        let scale = shown.width > 0 ? box / max(shown.width, shown.height) : 0
        return PlayerBox(player: player)
            .frame(width: size.width * scale, height: size.height * scale)
            .offset(x: -shown.minX * scale, y: -shown.minY * scale)
            .frame(width: shown.width * scale, height: shown.height * scale, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .gesture(DragGesture()
                .onChanged { drag in
                    guard square, scale > 0 else { return }
                    // Bắt đầu từ vị trí đã kẹp trong hình, để kéo ngược lại ăn ngay
                    let from = dragCenter ?? CGPoint(x: window.midX / size.width, y: window.midY / size.height)
                    dragCenter = from
                    center = CGPoint(x: from.x - drag.translation.width / scale / size.width,
                                     y: from.y - drag.translation.height / scale / size.height)
                }
                .onEnded { _ in dragCenter = nil })
            .frame(width: box, height: box)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Thanh thời gian

    private enum Grip { case left, middle, right }

    private var timeline: some View {
        let unit = duration > 0 ? track / duration : 0
        let x = start * unit
        let w = length * unit
        return ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(Array(frames.enumerated()), id: \.offset) { _, image in
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: track / CGFloat(frames.count), height: 56)
                        .clipped()
                }
            }
            .frame(width: track, height: 56, alignment: .leading)
            .background(.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, x), height: 56)
            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, track - x - w), height: 56).offset(x: x + w)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.ring, lineWidth: 3)
                .contentShape(Rectangle())
                .frame(width: max(w, 8), height: 60)
                .offset(x: x)
                .gesture(drag(.middle, unit))
            handle.offset(x: x - 14).gesture(drag(.left, unit))
            handle.offset(x: x + w).gesture(drag(.right, unit))
        }
        .frame(width: track, height: 62)
        .padding(.horizontal, 14)
        .coordinateSpace(name: "timeline")
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color.ring)
            .frame(width: 14, height: 62)
            .overlay { Capsule().fill(.white).frame(width: 2, height: 20) }
            .contentShape(Rectangle())
    }

    private func drag(_ grip: Grip, _ unit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
            .onChanged { value in
                guard unit > 0 else { return }
                let from = dragStart ?? (start, length)
                dragStart = from
                let move = value.translation.width / unit
                let end = from.start + from.length
                switch grip {
                case .middle:
                    start = min(max(from.start + move, 0), duration - from.length)
                case .left:
                    start = min(max(from.start + move, max(0, end - stickerSeconds)), max(0, end - shortest))
                    length = end - start
                case .right:
                    length = max(min(from.length + move, stickerSeconds, duration - start), min(shortest, duration - start))
                }
                scrub(grip == .right ? start + length : start)
            }
            .onEnded { _ in
                dragStart = nil
                loop()
            }
    }

    // MARK: Phát lặp đoạn đã chọn

    /// Lặp nối liền đúng đoạn đã chọn: hệ thống xếp sẵn lượt sau nên không khựng ở chỗ quay lại.
    private func loop() {
        guard let asset else { return }
        looper?.disableLooping()
        player.removeAllItems()
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                duration: CMTime(seconds: length, preferredTimescale: 600))
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset), timeRange: range)
        player.play()
    }

    /// Đang kéo thì dừng và hiện đúng khung hình ở mép đang chỉnh.
    private func scrub(_ t: Double) {
        guard let asset else { return }
        if looper != nil {
            looper?.disableLooping()
            looper = nil
            player.removeAllItems()
            player.insert(AVPlayerItem(asset: asset), after: nil)
        }
        player.pause()
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func load() async {
        let asset = AVURLAsset(url: url)
        guard let total = try? await asset.load(.duration).seconds,
              let video = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await video.load(.naturalSize, .preferredTransform) else { return }
        let turned = natural.applying(transform)
        size = CGSize(width: abs(turned.width), height: abs(turned.height))
        duration = total
        length = min(stickerSeconds, total)

        self.asset = asset
        player.isMuted = true
        loop()

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        for i in 0..<10 {
            let at = CMTime(seconds: total * (Double(i) + 0.5) / 10, preferredTimescale: 600)
            if let frame = try? await generator.image(at: at).image {
                frames.append(NSImage(cgImage: frame, size: .zero))
            }
        }
    }
}
