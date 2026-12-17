import SwiftUI
import AppKit

/// Một lượt quẹt: danh sách ảnh chụp lại lúc mở, đi từng cái một.
struct Deck {
    var names: [String]
    var index = 0
    var sent = 0
    var skipped = 0
    var history: [SwipeChoice] = []
}

enum SwipeChoice { case push, skip }

/// Vị trí thẻ đang kéo. Tách khỏi Model để mỗi nhích tay chỉ vẽ lại màn quẹt, không vẽ lại cả cửa sổ.
@MainActor
final class SwipeMotion: ObservableObject {
    static let threshold: CGFloat = 120
    @Published var offset: CGSize = .zero {
        didSet {
            // Gõ nhẹ bàn di chuột khi kéo vừa đủ để tính là chọn
            let armedNow = abs(offset.width) > Self.threshold && abs(offset.width) < 600
            if armedNow && !armed { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            armed = armedNow
        }
    }
    private var armed = false
}

extension Model {
    /// Mở chế độ quẹt với các GIF đang lọc; mặc định bỏ qua ảnh đã đẩy lên gói này.
    func startSwipe(includePushed: Bool = false) {
        guard deletion == nil, choices.isEmpty, !showHelp else { return }
        if section.isVideo || section.isPage { section = .all }
        detail = nil
        clearSelection()
        swipeAll = includePushed
        let title = packTitle
        motion.offset = .zero
        flying = false
        deck = Deck(names: visible.map(\.name).filter { includePushed || !store.isPushed($0, pack: title) })
    }

    /// Ảnh đang đứng đầu (bỏ qua cái đã bị xoá).
    func deckItem(_ step: Int = 0) -> Item? {
        let left = deckItems(step + 1)
        return left.count > step ? left[step] : nil
    }

    /// Vài ảnh trên cùng của chồng thẻ.
    func deckItems(_ count: Int) -> [Item] {
        guard let d = deck else { return [] }
        let byName = Dictionary(gifs.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return Array(d.names.dropFirst(d.index).lazy.compactMap { byName[$0] }.prefix(count))
    }

    func decide(_ choice: SwipeChoice) {
        guard !flying, deletion == nil, let item = deckItem(), let i = deck?.names.firstIndex(of: item.name) else { return }
        if choice == .push {
            // Chưa cài bot thì giữ nguyên ảnh, không trôi mất
            guard canPush() else { settle(); return }
            enqueue(item.name)
        }
        flying = true
        let side: CGFloat = choice == .push ? 1 : -1
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            motion.offset = CGSize(width: side * 1100, height: motion.offset.height + 60)
        } completion: {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                self.deck?.index = i + 1
                self.deck?.history.append(choice)
                if choice == .push { self.deck?.sent += 1 } else { self.deck?.skipped += 1 }
                self.motion.offset = .zero
            }
            self.flying = false
        }
    }

    /// Lùi về ảnh trước, thẻ bay ngược lại từ phía đã đi. Sticker đã gửi thì không rút lại được.
    func goBack() {
        guard !flying, let d = deck, d.index > 0 else { return }
        let last = d.history.last ?? .skip
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            motion.offset = CGSize(width: last == .push ? 900 : -900, height: 40)
            deck?.index = d.index - 1
            _ = deck?.history.popLast()
            if last == .skip { deck?.skipped = max(0, d.skipped - 1) }
        }
        DispatchQueue.main.async { self.settle() }
    }

    func settle() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { motion.offset = .zero }
    }

    /// Kéo đủ xa, hoặc hất nhanh, thì tính là chọn; chưa đủ thì nảy về giữa.
    func endDrag(predicted: CGSize? = nil) {
        let now = motion.offset
        let end = predicted ?? now
        if now.width > SwipeMotion.threshold || end.width > 320 || now.height < -140 { decide(.push) }
        else if now.width < -SwipeMotion.threshold || end.width < -320 { decide(.skip) }
        else { settle() }
    }

    /// Vuốt hai ngón trên bàn di chuột.
    func handleScroll(_ event: NSEvent) -> Bool {
        guard deck != nil, deletion == nil, !showHelp, event.hasPreciseScrollingDeltas else { return false }
        if event.momentumPhase != [] || flying { return true }
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        switch event.phase {
        case .began, .changed:
            motion.offset.width += sign * event.scrollingDeltaX
            motion.offset.height += sign * event.scrollingDeltaY
        case .ended, .cancelled:
            endDrag()
        default: break
        }
        return true
    }

    /// Phím trong chế độ quẹt. Nuốt luôn các phím khác để không đụng vào lưới phía sau.
    func swipeKey(_ event: NSEvent) -> Bool {
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "z" { goBack(); return true }
            return false
        }
        // Giữ phím không được đẩy liên tục
        if event.isARepeat { return true }
        switch event.keyCode {
        case 53: deck = nil                    // Esc
        case 124, 126: decide(.push)           // → ↑
        case 123: decide(.skip)                // ←
        case 51, 117: if let item = deckItem() { askDeleteGifs([item]) }
        default: break
        }
        return true
    }

    // MARK: Hàng đợi đẩy

    func enqueue(_ name: String) {
        guard !queue.contains(name) else { return }
        queue.append(name)
        guard !pumping else { return }
        pumping = true
        Task {
            while let next = queue.first {
                if busy { try? await Task.sleep(for: .milliseconds(300)); continue }
                let ok = await send(next)
                // Lỗi thì dừng cả hàng, không đẩy tiếp mù quáng
                if ok { if !queue.isEmpty { queue.removeFirst() } }
                else { status += String(localized: " Đã dừng hàng chờ (\(queue.count) ảnh chưa đẩy)."); queue = [] }
            }
            pumping = false
        }
    }

    private func send(_ name: String) async -> Bool {
        if !stickers.contains(name) {
            let made = await withCheckedContinuation { done in
                makeSticker(name) { done.resume(returning: $0) }
            }
            if !made { return false }
        }
        return await withCheckedContinuation { done in
            push([name]) { done.resume(returning: $0) }
        }
    }
}

struct SwipeView: View {
    @ObservedObject var m: Model
    @ObservedObject var motion: SwipeMotion

    var body: some View {
        let stack = m.deckItems(3)
        let item = stack.first
        // 0 → 1 theo độ kéo: thẻ phía sau lớn dần lên thế chỗ
        let progress = min(1, abs(motion.offset.width) / 220)
        ZStack {
            SmokeBackground()
            // Ánh xanh / đỏ lan từ mép phía đang kéo
            LinearGradient(colors: [(motion.offset.width > 0 ? Color.green : .red).opacity(0.28 * progress), .clear],
                           startPoint: motion.offset.width > 0 ? .trailing : .leading, endPoint: .center)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 14) {
                header
                GeometryReader { geo in
                    ZStack {
                        if item == nil { finished }
                        // Khoá theo ảnh: thẻ sau được đôn lên chứ không dựng lại nên không chớp
                        ForEach(Array(stack.enumerated().reversed()), id: \.element.url) { depth, card in
                            layer(card, depth: depth, progress: progress, in: geo.size)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                if let item { controls(item) }
                Text(m.queue.isEmpty ? m.status : String(localized: "Đang chờ đẩy \(m.queue.count) · \(m.status)"))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    .contentTransition(.numericText())
                CancelButton(m: m)
            }
            .padding(20)
        }
        .task(id: item?.url) { GifCache.preload(stack.map(\.url)) }
    }

    private func layer(_ item: Item, depth: Int, progress: CGFloat, in size: CGSize) -> some View {
        let top = depth == 0
        let level = top ? 0 : max(0, CGFloat(depth) - progress)
        return card(item, in: size)
            .overlay(alignment: .topLeading) { if top { stamp(String(localized: "ĐẨY ✈︎"), .green, motion.offset.width / SwipeMotion.threshold) } }
            .overlay(alignment: .topTrailing) { if top { stamp(String(localized: "BỎ QUA"), .red, -motion.offset.width / SwipeMotion.threshold) } }
            .scaleEffect(1 - level * 0.06)
            .offset(y: level * 22)
            .opacity(1 - level * 0.35)
            .offset(top ? motion.offset : .zero)
            .rotationEffect(.degrees(top ? motion.offset.width / 24 : 0), anchor: .bottom)
            .gesture(DragGesture()
                .onChanged { if !m.flying { motion.offset = $0.translation } }
                .onEnded { m.endDrag(predicted: $0.predictedEndTranslation) }, isEnabled: top)
            .transition(.identity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { m.deck = nil } label: { Label("Đóng", systemImage: "xmark") }.buttonStyle(.glass)
            Spacer()
            if let d = m.deck {
                Text("\(min(d.index + 1, d.names.count)) / \(d.names.count)").font(.title3.bold()).monospacedDigit()
            }
            Spacer()
            Toggle("Gồm ảnh đã đẩy", isOn: Binding(get: { m.swipeAll }, set: { m.startSwipe(includePushed: $0) }))
                .toggleStyle(.switch)
        }
    }

    private func card(_ item: Item, in size: CGSize) -> some View {
        // Vừa khít khung mà không méo ảnh
        let width = min(size.width - 40, (size.height - 56) * item.ratio, 640)
        return GifView(url: item.url)
            .frame(width: max(width, 100), height: max(width, 100) / item.ratio)
            .allowsHitTesting(false)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.primary.opacity(0.15)) }
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 26))
    }

    private func stamp(_ text: String, _ color: Color, _ strength: CGFloat) -> some View {
        Text(text)
            .font(.title.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(color.opacity(0.85), in: Capsule())
            .padding(18)
            .scaleEffect(0.6 + 0.4 * max(0, min(1, strength)))
            .opacity(max(0, min(1, strength)))
    }

    private func controls(_ item: Item) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(["😺", "😂", "😍", "😎", "😭", "🔥", "👍"], id: \.self) { e in
                    Button { m.setEmoji(e, for: item.name) } label: {
                        Text(e).font(.title3).frame(width: 36, height: 32)
                            .background(.primary.opacity(m.emoji(for: item.name) == e ? 0.18 : 0),
                                        in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
            .glassEffect()
            HStack(spacing: 18) {
                round("arrow.uturn.backward", String(localized: "Quay lại (⌘Z)"), size: 46) { m.goBack() }
                    .disabled((m.deck?.index ?? 0) == 0)
                round("xmark", String(localized: "Bỏ qua (←)"), size: 62, color: .red) { m.decide(.skip) }
                round("paperplane.fill", String(localized: "Đẩy lên Telegram (→)"), size: 76, color: .green) { m.decide(.push) }
                round("trash", String(localized: "Xoá (⌫)"), size: 46) { m.askDeleteGifs([item]) }
                    .disabled(m.busy)
            }
            Text("← bỏ qua    → đẩy Telegram    ⌘Z quay lại    Esc đóng")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func round(_ icon: String, _ help: String, size: CGFloat, color: Color = .primary,
                       _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .glassEffect(.regular.interactive(), in: Circle())
        .help(help)
    }

    private var finished: some View {
        let d = m.deck
        return ContentUnavailableView {
            Label(d?.names.isEmpty == true ? String(localized: "Không còn ảnh nào chưa đẩy") : String(localized: "Đã xem hết"), systemImage: "checkmark.circle")
        } description: {
            Text(d?.names.isEmpty == true ? String(localized: "Bật \"Gồm ảnh đã đẩy\" để xem lại.")
                 : String(localized: "Đẩy \(d?.sent ?? 0), bỏ qua \(d?.skipped ?? 0)."))
        } actions: {
            Button("Đóng") { m.deck = nil }.buttonStyle(.glassProminent)
        }
    }
}

/// Nút lún xuống khi bấm.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
