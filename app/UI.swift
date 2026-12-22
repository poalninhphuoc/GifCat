// Bộ giao diện dùng chung của cả app.
// Làm màn mới hay nút mới thì lấy ở đây trước; thiếu thì thêm vào đây, đừng vẽ riêng trong từng màn.
import SwiftUI
import AppKit

// MARK: Màu và nền

extension Color {
    /// Màu tự đổi theo chế độ sáng / tối.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: 1)
        })
    }
    static let smoke = Color(light: 0x4a4e57, dark: 0x747a86)     // nền nút chính
    static let ring = Color(light: 0x4a4e57, dark: 0xe8e9ec)      // viền đang chọn
}

struct SmokeBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(light: 0xf7f8f9, dark: 0x2a2c30), Color(light: 0xdfe1e4, dark: 0x18191c),
                                Color(light: 0xeceef0, dark: 0x212327)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

// MARK: Khung của một màn

/// Dòng đầu của mọi màn: tên màn bên trái, nút của màn bên phải.
struct PageHeader<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.title2.bold()).lineLimit(1)
            Spacer(minLength: 8)
            actions
        }
        .frame(minHeight: 30) // màn có nút hay không thì tên màn vẫn nằm cùng một chỗ
    }
}

/// Màn dạng trang cuộn (Cài đặt, Gói sticker).
struct ScrollPage<Actions: View, Content: View>: View {
    let title: String
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: title) { actions }
                content.controlSize(.large)
            }
            .pagePadding()
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    /// Lề chung của mọi màn.
    func pagePadding() -> some View { padding(.horizontal, 18).padding(.top, 8) }

    func panel(_ radius: CGFloat = 18) -> some View { glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius)) }

    /// Khối nội dung trong một màn.
    func card() -> some View { padding(18).frame(maxWidth: .infinity, alignment: .leading).panel() }

    /// Nền và viền của thứ bấm để chọn (gói, loại, emoji).
    func selectable(_ on: Bool, in shape: some InsettableShape) -> some View {
        background(.primary.opacity(on ? 0.16 : 0.05), in: shape)
            .overlay { shape.strokeBorder(on ? Color.ring : .primary.opacity(0.1)) }
            .contentShape(shape)
            .animation(Motion.quick, value: on)
    }

    /// Nhãn chữ trắng trên nền tối, để nổi trên ảnh.
    func hud(_ opacity: Double = 0.65, in shape: some Shape = Capsule()) -> some View {
        foregroundStyle(.white).background(.black.opacity(opacity), in: shape)
    }
}

// MARK: Nút và nhãn

/// Nút lún xuống khi bấm.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.18, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

/// Nền sáng nhẹ khi rê chuột vào nút chỉ có biểu tượng.
struct HoverFill: ViewModifier {
    var on = false
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(on ? 0.14 : hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .animation(Motion.quick, value: hover)
            .onHover { hover = $0 }
    }
}

/// Nút tròn nền tối đặt đè lên ảnh.
struct OverlayButton: View {
    let icon: String
    var size: CGFloat = 28
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .hud(hover ? 0.9 : 0.65, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .scaleEffect(hover && !Motion.reduced ? 1.1 : 1)
        .animation(Motion.quick, value: hover)
        .onHover { hover = $0 }
    }
}

/// Emoji gợi ý cho sticker.
let quickEmojis = ["😺", "😂", "😍", "😎", "😭", "🔥", "👍"]

struct EmojiButton: View {
    let emoji: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(emoji).font(.title3)
                .frame(width: 36, height: 36)
                .selectable(on, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct Badge: View {
    let text: String
    let icon: String
    var on = true
    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(on ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: Capsule())
            .overlay { if !on { Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3])).opacity(0.4) } }
            .foregroundStyle(on ? .primary : .secondary)
    }
}

/// Chỉ hiện khi đang có việc huỷ được.
struct CancelButton: View {
    @ObservedObject var m: Model

    var body: some View {
        if let stop = m.stop {
            Button("Huỷ", action: stop).buttonStyle(.glass).controlSize(.small)
        }
    }
}

// MARK: Nhãn hiện ngay khi rê vào nút

/// Hình dáng của nhãn, dùng cả cho chỗ phải tự đặt vị trí (nút trên thanh tiêu đề).
struct TipLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .hud(0.88, in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct Tip: ViewModifier {
    let text: String
    let edge: Edge
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .onHover { hover = $0 }
            .overlay(alignment: alignment) {
                if hover {
                    // Khung 0 điểm đặt ở mép nút, nhãn tràn ra phía ngoài nên không đè lên nút
                    TipLabel(text: text)
                        .fixedSize()
                        .frame(width: sideways ? 0 : nil, height: sideways ? nil : 0, alignment: inward)
                        .offset(x: edge == .leading ? -8 : edge == .trailing ? 8 : 0,
                                y: edge == .top ? -6 : edge == .bottom ? 6 : 0)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: hover)
            .zIndex(hover ? 1 : 0)
            .accessibilityLabel(text)
    }

    private var sideways: Bool { edge == .leading || edge == .trailing }

    /// Cạnh của nhãn áp vào nút: ngược với phía nhãn nằm.
    private var inward: Alignment {
        switch edge {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
    }

    private var alignment: Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

extension View {
    func tip(_ text: String, _ edge: Edge = .top) -> some View { modifier(Tip(text: text, edge: edge)) }
}
