import SwiftUI
import AppKit
import AVFoundation

/// Đoạn và khung người dùng chọn cho một sticker.
struct Cut {
    var start: Double
    var length: Double
    /// Tốc độ phát: 2 là nhanh gấp đôi.
    var speed = 1.0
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

/// Kiểu khung: giữ nguyên, ô vuông, hoặc khoanh tuỳ ý trên hình.
private enum Frame { case full, square, free }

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
    @State private var frame = Frame.full
    /// Khung tự do, tính theo tỉ lệ 0…1 của hình.
    @State private var area = CGRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
    @State private var areaDrag: (grip: AreaGrip, from: CGRect)?
    @State private var speed = 1.0
    /// Xem trước theo tốc độ của sticker (khác GIF khi đoạn dài quá 3s).
    @State private var asSticker = false
    @State private var zoom = 1.0
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStart: (start: Double, length: Double)?
    @State private var dragCenter: CGPoint?

    private let box: CGFloat = 320
    private let track: CGFloat = 520
    private let shortest = 0.5

    private let speeds = [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]

    private var url: URL { dir("mp4/\(name).mp4") }
    /// GIF dài bao lâu sau khi đổi tốc độ.
    private var result: Double { length / speed }
    private var tooLong: Bool { result > stickerSeconds + 0.001 }
    /// Sticker không được quá 3s, nên đoạn dài thì tự tua thêm (sticker.sh tính giống vậy).
    private var stickerSpeed: Double { max(speed, length / stickerSeconds) }
    private var previewSpeed: Float { Float(asSticker && tooLong ? stickerSpeed : speed) }

    var body: some View {
        VStack(spacing: 14) {
            Text("Cắt đoạn và căn khung").font(.headline)
            preview.help(frame == .square ? String(localized: "Kéo hình để chọn vị trí khung")
                         : frame == .free ? String(localized: "Kéo trên hình để khoanh phần muốn lấy; kéo góc để chỉnh cỡ, kéo giữa để dời") : "")
            timeline
            VStack(alignment: .leading, spacing: 4) {
                Text("Giữ **\(seconds(length))**, từ \(seconds(start)) đến \(seconds(start + length)).")
                Text("Kết quả: GIF **\(seconds(result))**, sticker **\(seconds(min(result, stickerSeconds)))**.")
                if tooLong {
                    Label("Sticker Telegram tối đa 3 s nên sẽ tự tua \(times(stickerSpeed)) cho vừa. GIF giữ nguyên.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .monospacedDigit()
            .frame(width: track, alignment: .leading)
            HStack(spacing: 12) {
                Picker("Tốc độ", selection: $speed) {
                    ForEach(speeds, id: \.self) { Text(times($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer()
            }
            .frame(width: track)
            if tooLong {
                HStack(spacing: 12) {
                    Picker("Xem trước", selection: $asSticker) {
                        Text("GIF").tag(false)
                        Text("Sticker").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Spacer()
                }
                .frame(width: track)
            }
            HStack(spacing: 12) {
                Picker("Khung", selection: $frame) {
                    Text("Nguyên khung").tag(Frame.full)
                    Text("Vuông").tag(Frame.square)
                    Text("Tự do").tag(Frame.free)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                if frame == .square {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                    Slider(value: $zoom, in: 1...3).frame(width: 140)
                }
                if frame == .free {
                    Text("\(Int(area.width * size.width)) × \(Int(area.height * size.height))")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
            }
            .frame(width: track)
            HStack {
                Button("Huỷ") { done(nil) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Tạo GIF và sticker") { done(Cut(start: start, length: length, speed: speed, crop: crop)) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(duration == 0)
            }
            .frame(width: track)
        }
        .padding(20)
        .task { await load() }
        // Đổi tốc độ thì đoạn đang phát đổi nhịp ngay
        .onChange(of: previewSpeed) {
            player.defaultRate = previewSpeed
            if looper != nil { player.rate = previewSpeed }
        }
        .onDisappear {
            player.pause()
            looper?.disableLooping()
            looper = nil
        }
    }

    private func seconds(_ t: Double) -> String { String(format: "%.1f s", t) }
    private func times(_ s: Double) -> String { (s * 100).rounded() / 100 == s.rounded() ? "\(Int(s.rounded()))×" : "\(Double((s * 100).rounded() / 100))×" }

    // MARK: Khung hình

    /// Ô vuông cắt ra, tính theo điểm ảnh của video, luôn nằm trong hình.
    private var window: CGRect {
        let side = min(size.width, size.height) / zoom
        let x = min(max(center.x * size.width - side / 2, 0), size.width - side)
        let y = min(max(center.y * size.height - side / 2, 0), size.height - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }

    private var crop: String? {
        let w: CGRect
        switch frame {
        case .full: return nil
        case .square: w = window
        case .free: w = CGRect(x: area.minX * size.width, y: area.minY * size.height,
                               width: area.width * size.width, height: area.height * size.height)
        }
        return "\(Int(w.width)):\(Int(w.height)):\(Int(w.minX)):\(Int(w.minY))"
    }

    private var preview: some View {
        // Khung vuông thì chỉ hiện phần được cắt; khung tự do hiện cả hình để còn khoanh
        let square = frame == .square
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
            .overlay { if frame == .free && scale > 0 { areaEditor(CGSize(width: size.width * scale, height: size.height * scale)) } }
            .frame(width: box, height: box)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Khung tự do

    /// Góc đang kéo (x, y là phía nào), cả khung, hoặc đang khoanh khung mới.
    private enum AreaGrip { case corner(left: Bool, top: Bool), move, draw }

    private func areaEditor(_ view: CGSize) -> some View {
        let r = CGRect(x: area.minX * view.width, y: area.minY * view.height,
                       width: area.width * view.width, height: area.height * view.height)
        return ZStack(alignment: .topLeading) {
            // Làm tối phần bị bỏ
            Path { p in
                p.addRect(CGRect(origin: .zero, size: view))
                p.addRect(r)
            }
            .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
            Rectangle().strokeBorder(.white, lineWidth: 2)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(.white).frame(width: 12, height: 12).shadow(radius: 2)
                    .offset(x: (i % 2 == 0 ? r.minX : r.maxX) - 6, y: (i < 2 ? r.minY : r.maxY) - 6)
            }
        }
        .frame(width: view.width, height: view.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { dragArea($0, view) }
            .onEnded { _ in areaDrag = nil })
    }

    private func dragArea(_ drag: DragGesture.Value, _ view: CGSize) {
        func unit(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x / view.width, 0), 1), y: min(max(p.y / view.height, 0), 1))
        }
        let start = unit(drag.startLocation), now = unit(drag.location)
        if areaDrag == nil {
            // Bắt góc trong bán kính 16 điểm, không thì dời khung hoặc khoanh mới
            let p = drag.startLocation
            let left = abs(p.x - area.minX * view.width) < abs(p.x - area.maxX * view.width)
            let top = abs(p.y - area.minY * view.height) < abs(p.y - area.maxY * view.height)
            let corner = CGPoint(x: (left ? area.minX : area.maxX) * view.width, y: (top ? area.minY : area.maxY) * view.height)
            let grip: AreaGrip = hypot(p.x - corner.x, p.y - corner.y) < 16 ? .corner(left: left, top: top)
                : area.contains(start) ? .move : .draw
            areaDrag = (grip, area)
        }
        guard let (grip, from) = areaDrag else { return }
        let least = 0.1 // mỗi cạnh ít nhất 10% hình, nhỏ hơn thì sticker vỡ nét
        switch grip {
        case .move:
            area.origin = CGPoint(x: min(max(from.minX + now.x - start.x, 0), 1 - from.width),
                                  y: min(max(from.minY + now.y - start.y, 0), 1 - from.height))
        case .corner(let left, let top):
            let x0 = left ? min(now.x, from.maxX - least) : from.minX
            let x1 = left ? from.maxX : max(now.x, from.minX + least)
            let y0 = top ? min(now.y, from.maxY - least) : from.minY
            let y1 = top ? from.maxY : max(now.y, from.minY + least)
            area = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        case .draw:
            // Chỉ bấm một cái thì giữ nguyên khung cũ
            guard hypot(drag.translation.width, drag.translation.height) > 4 else { return }
            let w = max(abs(now.x - start.x), least), h = max(abs(now.y - start.y), least)
            area = CGRect(x: min(min(start.x, now.x), 1 - w), y: min(min(start.y, now.y), 1 - h), width: w, height: h)
        }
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
                    start = min(max(from.start + move, 0), max(0, end - shortest))
                    length = end - start
                case .right:
                    length = max(min(from.length + move, duration - start), min(shortest, duration - start))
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
        player.defaultRate = previewSpeed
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
