import AppKit
import HAMusicCore
import SwiftUI

// Hiệu ứng chuyển động dùng chung. Chỉ chạy khi có việc xảy ra, không có gì lặp mãi ngoài lúc đang tải.

@MainActor
enum Motion {
    /// Tôn trọng "Giảm chuyển động" của macOS: vẫn mờ dần, nhưng không trượt, nảy hay phóng to.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static let page = Animation.smooth(duration: 0.32)
    static let hover = Animation.easeOut(duration: 0.13)
    static let list = Animation.smooth(duration: 0.3)

    /// Trang mới trượt vào theo hướng đi, trang cũ tắt nhanh để hai trang không chồng chữ lên nhau.
    static func turn(_ direction: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: reduced ? 0 : direction * 28)),
                    removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}

/// Nút phẳng lún nhẹ khi bấm.
struct PressStyle: ButtonStyle {
    var scale = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduced ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

// MARK: Danh sách

private struct Reveal: ViewModifier {
    let index: Int
    @State private var shown: Bool

    init(index: Int, settled: Bool) {
        self.index = index
        _shown = State(initialValue: settled)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || Motion.reduced ? 0 : 14)
            .onAppear {
                guard !shown else { return }
                // chỉ các dòng đầu lần lượt hiện, phần dưới màn hình không phải chờ
                withAnimation(.smooth(duration: 0.35).delay(Double(min(index, 14)) * 0.022)) { shown = true }
            }
    }
}

/// Bật `settled` một lúc sau khi danh sách có dữ liệu.
private struct Settle: ViewModifier {
    let isEmpty: Bool
    @Binding var settled: Bool

    func body(content: Content) -> some View {
        content.task(id: isEmpty) {
            if isEmpty { settled = false; return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { settled = true }
        }
    }
}

extension View {
    /// Các dòng lần lượt hiện ra ở lần đầu có dữ liệu. Dòng tạo ra sau đó (cuộn, tải thêm) hiện ngay.
    /// Mỗi dòng tự giữ trạng thái: dòng của `List` được tạo muộn hơn, đổi một biến chung thì nó không kịp chạy hiệu ứng.
    func reveal(_ index: Int, settled: Bool) -> some View { modifier(Reveal(index: index, settled: settled)) }
    func settles(_ settled: Binding<Bool>, isEmpty: Bool) -> some View { modifier(Settle(isEmpty: isEmpty, settled: settled)) }
}

/// Khung xám giữ chỗ trong lúc tải, thở nhẹ. Hiện trễ một chút để trang tải nhanh không bị chớp.
struct Skeleton: View {
    enum Shape { case rows, cards }
    @Environment(Store.self) private var store
    var shape = Shape.rows
    @State private var shown = false
    @State private var dim = false

    var body: some View {
        Group {
            switch shape {
            case .rows:
                VStack(spacing: 0) { ForEach(0..<9, id: \.self) { row($0) } }
            case .cards:
                let size = store.theme.cardSize
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                    ForEach(0..<12, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: max(store.theme.cornerRadius, size * 0.07), style: .continuous).frame(width: size, height: size)
                            Capsule().frame(width: size * 0.7, height: 10)
                            Capsule().frame(width: size * 0.45, height: 8)
                        }
                    }
                }
            }
        }
        .foregroundStyle(.primary.opacity(0.09))
        .opacity(dim ? 0.45 : 1)
        .animation(Motion.reduced ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: dim)
        .opacity(shown ? 1 : 0)
        .animation(.easeIn(duration: 0.2).delay(0.15), value: shown)
        .onAppear { shown = true; dim = true }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel("Đang tải")
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 12) {
            if store.theme.artworkSize > 0 {
                RoundedRectangle(cornerRadius: min(store.theme.cornerRadius, store.theme.artworkSize / 2), style: .continuous)
                    .frame(width: store.theme.artworkSize, height: store.theme.artworkSize)
            }
            VStack(alignment: .leading, spacing: 7) {
                // độ dài so le cho giống tên bài thật
                Capsule().frame(width: [190, 140, 230, 165, 120][index % 5], height: 10)
                Capsule().frame(width: [110, 85, 95, 130, 70][index % 5], height: 8)
            }
            Spacer(minLength: 0)
            Capsule().frame(width: 34, height: 8)
        }
        .padding(.horizontal, 8).frame(height: store.theme.rowHeight)
    }
}

// MARK: Thả tim

/// Hình trái tim: vừa thích thì nảy lên và bắn ra vài hạt cùng màu nhấn.
struct Heart: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    var size: CGFloat = 13
    var idle = AnyShapeStyle(.secondary)
    @State private var beats = 0

    private struct Beat { var scale = 1.0; var spread = 0.0; var fade = 0.0 }

    var body: some View {
        let liked = store.isLiked(item)
        Image(systemName: liked ? "heart.fill" : "heart").font(.system(size: size))
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(liked ? AnyShapeStyle(.tint) : idle)
            .keyframeAnimator(initialValue: Beat(), trigger: beats) { heart, beat in
                heart.scaleEffect(beat.scale).background { Burst(size: size, spread: beat.spread, fade: beat.fade) }
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(0.6, duration: 0.09)
                    SpringKeyframe(1.4, duration: 0.17, spring: .snappy)
                    SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                }
                KeyframeTrack(\.spread) {
                    LinearKeyframe(0, duration: 0.09)
                    CubicKeyframe(1, duration: 0.5)
                }
                KeyframeTrack(\.fade) {
                    LinearKeyframe(0, duration: 0.09)
                    LinearKeyframe(1, duration: 0.02)
                    LinearKeyframe(1, duration: 0.2)
                    LinearKeyframe(0, duration: 0.28)
                }
            }
            // theo lần bấm chứ không theo `liked`: dòng được tái sử dụng cho bài khác cũng làm `liked` đổi
            .onChange(of: store.lastLike?.count) {
                if let last = store.lastLike, last.item.isSame(as: item), !Motion.reduced { beats += 1 }
            }
    }
}

private struct Burst: View {
    let size: CGFloat
    let spread: Double
    let fade: Double

    var body: some View {
        if fade > 0 {
            ZStack {
                Circle().strokeBorder(.tint, lineWidth: 1.5 * (1 - spread))
                    .frame(width: size * (0.8 + 1.5 * spread), height: size * (0.8 + 1.5 * spread))
                ForEach(0..<8, id: \.self) { index in
                    let dot = size * (index.isMultiple(of: 2) ? 0.24 : 0.16) * (1 - 0.5 * spread)
                    Circle().fill(.tint).frame(width: dot, height: dot)
                        .offset(y: -size * (0.5 + 0.95 * spread))
                        .rotationEffect(.degrees(Double(index) * 45 + 22.5))
                }
            }
            .opacity(fade)
            .allowsHitTesting(false)
        }
    }
}
