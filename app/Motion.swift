// Chuyển động dùng chung của cả app: cùng một nhịp ở mọi màn.
// Bật "Giảm chuyển động" trong Cài đặt hệ thống thì chỉ còn mờ dần, không phóng, trượt hay nảy.
import SwiftUI
import AppKit

@MainActor
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Rê chuột, đổi trạng thái nhỏ.
    static let quick = Animation.snappy(duration: 0.12)
    /// Mở màn, đổi mục, hiện thanh.
    static let smooth = Animation.smooth(duration: 0.18)
    /// Phóng to, bung ra: nảy rất nhẹ.
    static var open: Animation { reduced ? .easeOut(duration: 0.1) : .spring(response: 0.22, dampingFraction: 0.88) }

    /// Phóng ra từ chỗ vừa bấm, đóng thì thu về chỗ đó.
    static func zoom(from point: UnitPoint) -> AnyTransition {
        reduced ? .opacity : .scale(scale: 0.24, anchor: point).combined(with: .opacity)
    }
    static func slide(_ edge: Edge) -> AnyTransition { reduced ? .opacity : .move(edge: edge).combined(with: .opacity) }
    static func pop(_ anchor: UnitPoint = .center) -> AnyTransition { reduced ? .opacity : .scale(scale: 0.85, anchor: anchor).combined(with: .opacity) }
    /// Sang mục kế tiếp: cái mới trượt nhẹ vào từ phía đang đi tới.
    static func step(_ by: Int) -> AnyTransition {
        reduced ? .opacity : .asymmetric(insertion: .offset(x: by < 0 ? -40 : 40).combined(with: .opacity), removal: .opacity)
    }
}

/// Nội dung vừa mở thì hiện dần và nhích lên một chút.
private struct Entrance: ViewModifier {
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || Motion.reduced ? 0 : 6)
            .onAppear { withAnimation(Motion.smooth) { shown = true } }
    }
}

/// Lắc ngang khi nhập sai.
private struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 6), y: 0))
    }
}

private struct ShakeOnError: ViewModifier {
    let error: String
    @State private var times: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .modifier(Shake(animatableData: times))
            .onChange(of: error) {
                guard !error.isEmpty, !Motion.reduced else { return }
                withAnimation(.linear(duration: 0.3)) { times += 1 }
            }
    }
}

/// Thanh dung lượng chạy dần tới độ dài của nó.
struct GrowBar: View {
    let part: CGFloat
    @State private var shown: CGFloat = 0
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.primary.opacity(0.08))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.ring).frame(width: shown > 0 ? max(4, geo.size.width * shown) : 0)
                }
        }
        .frame(height: 8)
        .onChange(of: part, initial: true) { withAnimation(Motion.reduced ? nil : .smooth(duration: 0.35)) { shown = part } }
    }
}

extension View {
    func entrance() -> some View { modifier(Entrance()) }
    func shake(on error: String) -> some View { modifier(ShakeOnError(error: error)) }
    /// Đổi biểu tượng mà hình này biến thành hình kia.
    func iconSwap(_ value: some Equatable) -> some View { contentTransition(.symbolEffect(.replace)).animation(Motion.quick, value: value) }
    /// Số nhảy từng chữ số.
    func rolling(_ value: some Equatable) -> some View { contentTransition(.numericText()).animation(Motion.quick, value: value) }
}
