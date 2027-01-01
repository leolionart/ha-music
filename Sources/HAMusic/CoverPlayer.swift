import AppKit
import HAMusicCore
import SwiftUI

/// Mini player nổi: bình thường chỉ có bìa và tên bài, rê chuột vào mới hiện nút.
struct CoverPlayer: View {
    static let size: CGFloat = 300
    let close: () -> Void
    let openApp: () -> Void

    var body: some View {
        Face(close: close, openApp: openApp)
            .frame(width: Self.size, height: Self.size)
            .modifier(MenuHost())
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .focusEffectDisabled()
            // chữ và nút nằm trên bìa phủ tối nên luôn dùng màu của nền tối
            .environment(\.colorScheme, .dark)
            .modifier(CoverColors())
    }

    private struct Face: View {
        @Environment(Store.self) private var store
        @Environment(MenuCenter.self) private var menu
        @State private var hovering = false
        let close: () -> Void
        let openApp: () -> Void

        var body: some View {
            // dùng bàn phím hay VoiceOver thì không có chuột để rê; chưa có bài thì bìa trống, hiện nút luôn
            let active = hovering || menu.opened != nil || store.keyboardFocus || store.current == nil || NSWorkspace.shared.isVoiceOverEnabled
            ZStack {
                cover(active)
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        SongText().font(.system(size: 16)).frame(maxWidth: .infinity, alignment: .leading)
                        if active, let media = store.current?.media, media.kind != nil { LikeButton(item: media, size: 16).transition(.opacity) }
                    }
                    if active {
                        VStack(spacing: 8) {
                            Scrubber(inline: true)
                            HStack(spacing: 8) {
                                PlayerPicker(iconOnly: true)
                                if store.player?.volume != nil { VolumeSlider() } else { Spacer(minLength: 0) }
                            }
                        }
                        .transition(rise)
                    } else {
                        ProgressLine().transition(.opacity)
                    }
                }
                .shadow(color: .black.opacity(active ? 0 : 0.35), radius: 5, y: 1)
                .padding(16)
                if active {
                    Transport().offset(y: -34).transition(Motion.reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
                    HStack {
                        corner("Mở HA Music", "macwindow", openApp)
                        Spacer()
                        corner("Đóng mini player", "xmark", close)
                    }
                    .padding(12).frame(maxHeight: .infinity, alignment: .top).transition(.opacity)
                }
            }
            .foregroundStyle(.white, .white.opacity(0.78))
            .tint(store.accent(.dark))
            .background { HoverArea { hovering = $0 } }
            .animation(.smooth(duration: 0.28), value: active)
        }

        private var rise: AnyTransition { Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: 12)) }

        private func corner(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
            Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(PillStyle(circle: true, height: 26)).help(title)
        }

        private func cover(_ active: Bool) -> some View {
            ZStack {
                Backdrop()
                if store.current != nil { Artwork(image: store.current?.artwork, size: CoverPlayer.size, corner: 0, keepsOld: true) }
                // nền nhoè đã tính sẵn từ bìa, khỏi dùng .blur() động
                if let palette = store.palette {
                    Image(nsImage: palette.backdrop).resizable().interpolation(.high).opacity(active ? 0.8 : 0).id(palette.key).transition(.opacity)
                }
                Color.black.opacity(active ? 0.42 : 0)
                LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.32), location: 0.74), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom).opacity(active ? 0 : 1)
            }
            .contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
            .rightClickMenu { store.current?.media.map { store.menu(for: $0) } ?? [] }
        }
    }
}

/// Vạch tiến độ mảnh, chỉ để nhìn.
private struct ProgressLine: View {
    @Environment(Store.self) private var store

    var body: some View {
        let duration = store.current?.duration ?? 0, progress = store.progress
        TimelineView(.animation(minimumInterval: 1, paused: !progress.running)) { context in
            let position = progress.position(at: max(context.date, progress.at), duration: duration)
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.28))
                Capsule().fill(.white.opacity(0.92)).frame(width: duration > 0 ? geo.size.width * min(max(position / duration, 0), 1) : 0)
            }
        }
        .frame(height: 3).accessibilityHidden(true)
    }
}

/// Biết chuột ở trong cửa sổ hay không kể cả khi đang dùng app khác, việc `.onHover` không bảo đảm.
struct HoverArea: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Area: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var leaving: Task<Void, Never>?
        private var inside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { enter(event) }

        // cửa sổ mở ra ngay dưới chuột thì không có lượt "vào", chỉ thấy chuột di chuyển
        override func mouseMoved(with event: NSEvent) { if !inside { enter(event) } }

        private func enter(_ event: NSEvent) {
            // sự kiện thật chỉ tính khi chuột đúng là đang ở trong, để nút không hiện rồi kẹt lại
            guard !ignores(event), event.timestamp == 0 || holdsMouse else { return }
            leaving?.cancel(); inside = true; changed(true)
        }

        /// Chuột thật của người đang dùng máy không được xen vào bản thử; sự kiện thử có timestamp 0.
        private func ignores(_ event: NSEvent) -> Bool { (window as? MainWindow)?.isPreview == true && event.timestamp != 0 }

        override func mouseExited(with event: NSEvent) {
            if ignores(event) { return }
            leaving?.cancel()
            leaving = Task { [weak self] in
                // đang giữ chuột kéo thanh âm lượng hay kéo cửa sổ thì chưa ẩn; chờ một chút để lướt qua mép không bị nháy
                repeat { try? await Task.sleep(for: .milliseconds(250)) } while !Task.isCancelled && NSEvent.pressedMouseButtons != 0
                guard let self, !Task.isCancelled, !self.holdsMouse || (self.window as? MainWindow)?.isPreview == true else { return }
                self.inside = false
                self.changed(false)
            }
        }

        private var holdsMouse: Bool {
            guard let window else { return false }
            return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.changed = changed }
}
