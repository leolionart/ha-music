import NhipCore
import SwiftUI

/// Thanh phát bằng kính nổi trên nội dung, danh sách cuộn bên dưới nó.
struct PlayerBar: View {
    @Environment(Store.self) private var store
    @State private var showVolume = false
    @State private var size = CGSize(width: 800, height: 62)
    /// Vị trí nút và bảng âm lượng trong cửa sổ; bấm ra ngoài hai chỗ này thì đóng bảng.
    @State private var volumeButton = CGRect.zero
    @State private var volumePanel = CGRect.zero

    var body: some View {
        HStack(spacing: 14) {
            // mở hàng đợi ở cửa sổ nhỏ: nhường chỗ cho tên bài và timeline, trộn và lặp vẫn có ở màn Đang phát
            Transport(compact: true, modes: size.width >= 520)
            HStack(spacing: 12) {
                Button { store.showNowPlaying = true } label: { GlowArtwork(image: store.current?.artwork, size: 44, strength: 0.7) }
                    .buttonStyle(PressStyle(scale: 0.92)).help("Mở màn Đang phát").accessibilityLabel("Mở màn Đang phát").disabled(store.current == nil)
                    .rightClickMenu { store.current?.media.map { store.menu(for: $0) } ?? [] }
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        SongText()
                        Spacer(minLength: 0)
                        if let media = store.current?.media, media.kind != nil { LikeButton(item: media) }
                    }
                    Scrubber(inline: true)
                }
            }
            .frame(minWidth: 150, maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                BarActions(spacing: 12, showVolume: $showVolume, volumeButton: $volumeButton)
                BarActions(showVolume: $showVolume, volumeButton: $volumeButton)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay(alignment: .bottomTrailing) {
            if showVolume {
                VolumePanel()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { volumePanel = $0 }
                    .onKeys { if $0.keyCode == 53 { showVolume = false; return true } else { return false } }
                    .onClicks { point in
                        if !volumePanel.insetBy(dx: -8, dy: -8).contains(point), !volumeButton.contains(point) { showVolume = false }
                    }
                    .padding(.bottom, size.height + 8)
                    .transition(Motion.reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.9, anchor: .bottomTrailing)))
            }
        }
        .animation(.snappy(duration: 0.2), value: showVolume)
        .onChange(of: store.player?.volume == nil) { showVolume = false }
        .padding(.horizontal, 18).padding(.bottom, 16).padding(.top, 6)
    }
}

/// Các nút bên phải thanh phát. Âm lượng nằm ngoài cùng để bảng của nó mở ngay phía trên.
private struct BarActions: View {
    @Environment(Store.self) private var store
    var spacing: CGFloat = 0
    @Binding var showVolume: Bool
    @Binding var volumeButton: CGRect

    var body: some View {
        HStack(spacing: spacing) {
            Button { store.showQueue.toggle() } label: { icon("list.bullet") }
                .foregroundStyle(store.showQueue ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .help(store.showQueue ? "Ẩn hàng đợi (⌘U)" : "Hiện hàng đợi (⌘U)")
                .accessibilityLabel("Hàng đợi").accessibilityAddTraits(store.showQueue ? .isSelected : [])
            PlayerPicker(iconOnly: true)
            let volume = store.player?.volume
            Button { showVolume.toggle() } label: {
                let symbol = Self.speaker(volume ?? 0)
                Image(systemName: symbol).contentTransition(.symbolEffect(.replace)).animation(.snappy(duration: 0.2), value: symbol)
                    // các hình rộng khác nhau: neo mép trái để thân loa đứng yên
                    .frame(width: 26, height: 26, alignment: .leading).contentShape(.rect)
            }
            .foregroundStyle(showVolume ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .disabled(volume == nil).help("Âm lượng (⌘↑ / ⌘↓)")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { volumeButton = $0 }
            .accessibilityLabel("Âm lượng").accessibilityValue("\(Int(volume ?? 0)) phần trăm")
            .accessibilityAdjustableAction { store.setVolume((volume ?? 0) + ($0 == .increment ? 5 : -5)) }
        }
        .font(.system(size: 15)).buttonStyle(PressStyle(scale: 0.82))
    }

    private static func speaker(_ volume: Double) -> String {
        switch volume {
        case ..<1: "speaker.slash.fill"
        case ..<34: "speaker.wave.1.fill"
        case ..<67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    private func icon(_ name: String) -> some View { Image(systemName: name).frame(width: 26, height: 26).contentShape(.rect) }
}

/// Thanh chỉnh âm nổi phía trên nút âm lượng.
private struct VolumePanel: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            VolumeSlider()
            Text("\(Int(store.player?.volume ?? 0))%").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                .frame(width: 34, alignment: .trailing).accessibilityHidden(true)
        }
        .padding(.leading, 18).padding(.trailing, 14).frame(width: 220, height: 40)
        .glassEffect(.regular, in: .capsule)
        .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        .contentShape(.capsule)
    }
}

struct SongText: View {
    @Environment(Store.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(store.current?.title ?? "Chưa phát bài nào").fontWeight(.semibold).lineLimit(1)
                QualityBadge(format: store.current?.format)
            }
            Text(store.phase == .offline ? "Mất kết nối, đang thử lại…" : store.current?.media?.artistLine ?? "")
                .font(.system(size: store.theme.fontSize - 2)).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentTransition(.opacity).animation(.easeInOut(duration: 0.3), value: store.current?.id)
        .help(store.current?.title ?? "")
    }
}

/// Màn Đang phát phủ kín cửa sổ, ánh sáng lấy từ bìa.
struct NowPlayingPage: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            song
            if store.showQueue {
                QueuePane()
                    .padding(.vertical, 8)
                    .frame(width: store.theme.queueWidth)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
                    .padding(.top, 64).padding([.trailing, .bottom], 16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.3), value: store.showQueue)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                Button("Hàng đợi", systemImage: "list.bullet") { store.showQueue.toggle() }
                    .foregroundStyle(store.showQueue ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .help(store.showQueue ? "Ẩn hàng đợi (⌘U)" : "Hiện hàng đợi (⌘U)")
                    .accessibilityAddTraits(store.showQueue ? .isSelected : [])
                Button("Mini player", systemImage: "pip.enter") { store.openMini() }.help("Chuyển sang mini player (⇧⌘M)")
                Button("Đóng", systemImage: "chevron.down") { store.showNowPlaying = false }
                    .keyboardShortcut(.cancelAction).help("Đóng (Esc)")
            }
            .labelStyle(.iconOnly).buttonStyle(.pillCircle)
            .padding(16)
        }
        .background { Backdrop(strength: 1.35) }
        .contentShape(.rect)
        .ignoresSafeArea()
    }

    private var title: String { store.current?.title ?? "Chưa phát bài nào" }

    /// Video thường có album trùng tên bài, không lặp lại.
    private var subtitle: String {
        let media = store.current?.media
        let album = media?.album?.name
        let repeated = album?.localizedCaseInsensitiveCompare(media?.name ?? "") == .orderedSame
        return [media?.artistLine, repeated ? nil : album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
    }

    private var song: some View {
        GeometryReader { geo in
            // phần chữ và nút cao khoảng 415, còn lại dành cho bìa
            let size = max(120, min(geo.size.width * 0.5, geo.size.height - 416, 460))
            VStack(spacing: 26) {
                Spacer(minLength: 30)
                GlowArtwork(image: store.current?.artwork, size: size, strength: 1.2)
                    // tạm dừng thì bìa lùi lại một chút
                    .scaleEffect(store.isPlaying || Motion.reduced ? 1 : 0.92)
                    .animation(.spring(duration: 0.5, bounce: 0.3), value: store.isPlaying)
                VStack(spacing: 5) {
                    Text(title).font(.system(size: 24, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    QualityBadge(format: store.current?.format, size: 17)
                }
                .multilineTextAlignment(.center)
                .frame(width: min(max(size * 1.3, 440), geo.size.width - 60))
                .contentTransition(.opacity).animation(.easeInOut(duration: 0.3), value: store.current?.id)
                .help(title)
                VStack(spacing: 14) {
                    Scrubber()
                    HStack {
                        if let media = store.current?.media, media.kind != nil { LikeButton(item: media, size: 18) } else { Color.clear.frame(width: 26, height: 26) }
                        Spacer()
                        Transport()
                        Spacer()
                        PlayerPicker(iconOnly: true)
                    }
                    if let media = store.current?.media, media.kind == .track {
                        HStack(spacing: 10) {
                            Button("Radio theo bài này", systemImage: "dot.radiowaves.left.and.right") { store.startRadio(media) }.buttonStyle(.pill)
                            MenuButton { store.menu(for: media) } label: { Image(systemName: "ellipsis") }
                                .buttonStyle(.pillCircle).accessibilityLabel("Thao tác khác")
                        }
                    }
                    if store.player?.volume != nil {
                        HStack(spacing: 10) {
                            Image(systemName: "speaker.fill"); VolumeSlider(); Image(systemName: "speaker.wave.3.fill")
                        }
                        .foregroundStyle(.secondary).font(.caption)
                    }
                }
                .frame(width: min(max(size * 1.15, 340), geo.size.width - 60))
                Spacer(minLength: 24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

struct NowPlaying: View {
    @Environment(Store.self) private var store
    let artwork: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            GlowArtwork(image: store.current?.artwork, size: artwork)
            SongText()
            Spacer(minLength: 0)
            if let media = store.current?.media, media.kind != nil { LikeButton(item: media) }
        }
    }
}

struct Transport: View {
    @Environment(Store.self) private var store
    var compact = false
    /// Hiện nút trộn và lặp.
    var modes = true

    var body: some View {
        let queue = store.queue
        HStack(spacing: compact ? 4 : 14) {
            if modes {
                icon("shuffle", "Trộn bài", active: queue?.shuffle == true && queue?.isRadio != true) { store.toggleShuffle() }
                    .disabled(queue?.isRadio == true)
            }
            icon("backward.fill", "Bài trước", size: compact ? 14 : 20) { store.previous() }
            icon(store.isPlaying ? "pause.fill" : "play.fill", store.isPlaying ? "Tạm dừng" : "Phát", size: compact ? 21 : 32) { store.playPause() }
            icon("forward.fill", "Bài kế", size: compact ? 14 : 20) { store.next() }
            if modes {
                icon(queue?.repeatMode == "one" ? "repeat.1" : "repeat", "Lặp lại", active: (queue?.repeatMode ?? "off") != "off") { store.cycleRepeat() }
                    .disabled(queue?.isRadio == true)
            }
        }
        .disabled(store.phase != .ready || store.player == nil)
    }

    private func icon(_ symbol: String, _ label: String, active: Bool = false, size: CGFloat = 14, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size))
                .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: max(28, size * 1.5), height: max(28, size * 1.3)).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.82)).help(label).accessibilityLabel(label)
    }
}

struct Scrubber: View {
    @Environment(Store.self) private var store
    var inline = false
    @State private var dragging: Double?

    var body: some View {
        let duration = store.current?.duration ?? 0
        let progress = store.progress
        // chỉ vẽ lại mỗi giây khi đang phát
        TimelineView(.animation(minimumInterval: 1, paused: !progress.running)) { context in
            let position = dragging ?? progress.position(at: max(context.date, progress.at), duration: duration)
            HStack(spacing: 6) {
                Text(clock(position)).frame(width: inline ? 32 : 44, alignment: .leading)
                // ở thanh phát chỉ nới xuống dưới, phía trên là nút tim
                KnobTrack(fraction: duration > 0 ? position / duration : 0, thickness: inline ? 4 : 6, knob: inline ? 13 : 16,
                          reach: EdgeInsets(top: inline ? 1 : 6, leading: 6, bottom: inline ? 9 : 6, trailing: 6)) {
                    dragging = $0 * duration
                } ended: {
                    if let dragging { store.seek(to: dragging) }
                    dragging = nil
                }
                .disabled(duration <= 0)
                .frame(height: inline ? 12 : 18)
                Text(clock(duration)).frame(width: inline ? 32 : 44, alignment: .trailing)
            }
            .font(.system(size: inline ? 10 : 11)).monospacedDigit().foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Vị trí phát")
            .accessibilityValue("\(clock(position)) trên \(clock(duration))")
            .accessibilityAdjustableAction { store.seek(to: min(max(position + ($0 == .increment ? 10 : -10), 0), duration)) }
        }
    }
}

struct VolumeSlider: View {
    @Environment(Store.self) private var store
    var body: some View {
        LevelSlider(value: Binding(get: { store.player?.volume ?? 0 }, set: { store.setVolume($0) }))
            .disabled(store.player?.volume == nil)
            .help("Âm lượng (⌘↑ / ⌘↓)").accessibilityLabel("Âm lượng")
    }
}

struct PlayerPicker: View {
    @Environment(Store.self) private var store
    var iconOnly = false
    var body: some View {
        MenuButton { store.playerMenu() } label: {
            HStack(spacing: 6) {
                Image(systemName: store.player.map(store.isLocal) == true ? "laptopcomputer" : "hifispeaker.fill").frame(minWidth: 26)
                if !iconOnly { Text(store.player.map(store.label) ?? "Chọn loa").lineLimit(1) }
            }
            .frame(minHeight: 26).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: iconOnly, vertical: true)
        .help("Chọn loa, đang chọn \(store.player.map(store.label) ?? "chưa có")").accessibilityLabel("Chọn loa, đang chọn \(store.player.map(store.label) ?? "chưa có")")
    }
}

struct QueuePane: View {
    enum Tab { case queue, similar }
    @Environment(Store.self) private var store
    @State private var tab = Tab.queue

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Segments(options: [(Tab.queue, "Hàng đợi"), (.similar, "Cùng style")], selection: $tab, fills: true)
                MenuButton { store.queueMenu() } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect) }
                    .buttonStyle(.plain).help("Tuỳ chọn hàng đợi").accessibilityLabel("Tuỳ chọn hàng đợi")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            if store.queue?.isRadio == true, tab == .queue {
                Label("Đang phát radio, bài mới tự nối vào", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 6)
            }
            if tab == .queue { queue } else { SimilarPane() }
        }
        #if DEBUG
        .onChange(of: Preview.editing, initial: true) { if Preview.editing { tab = .similar } }
        #endif
    }

    private var queue: some View {
        List(store.queueItems) { item in
            Button { store.playQueueItem(item) } label: {
                PaneRow(title: item.title, subtitle: item.media?.artistLine ?? "", artwork: item.artwork, format: item.format, isCurrent: item.id == store.current?.id)
            }
            .buttonStyle(.plain)
            .rightClickMenu { store.menu(for: item) }
            .plainRow()
        }
        .listStyle(.plain).scrollContentBackground(.hidden).scrollEdgeEffectStyle(.soft, for: .top)
        .overlay { if store.queueItems.isEmpty { Text("Hàng đợi trống.").foregroundStyle(.secondary) } }
    }
}

struct PaneRow: View {
    let title: String
    let subtitle: String
    let artwork: ItemImage?
    let format: AudioFormat?
    var isCurrent = false

    var body: some View {
        HStack(spacing: 10) {
            Artwork(image: artwork, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title).lineLimit(1).foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    QualityBadge(format: format, size: 11)
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 42).contentShape(.rect)
    }
}

/// Gợi ý theo bài đang phát, tự đổi khi sang bài khác.
struct SimilarPane: View {
    @Environment(Store.self) private var store
    @State private var pager = Pager()

    private struct Key: Equatable { let uri: String?; let ready: Bool; let tags: Int }

    var body: some View {
        let seed = store.current?.media.flatMap { $0.kind == .track ? $0 : nil }
        VStack(spacing: 0) {
            if let seed, !pager.items.isEmpty {
                Button { store.startRadio(seed) } label: {
                    Label("Phát radio theo bài này", systemImage: "dot.radiowaves.left.and.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill).padding(.horizontal, 14).padding(.bottom, 8)
            }
            List(Array(pager.items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 4) {
                    Button { store.play([item]) } label: {
                        PaneRow(title: item.title, subtitle: item.artistLine, artwork: item.artwork, format: item.bestFormat)
                    }
                    .buttonStyle(.plain)
                    Button("Phát kế tiếp", systemImage: "text.line.first.and.arrowtriangle.forward") { store.play([item], option: .next) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Phát kế tiếp")
                }
                .rightClickMenu { store.menu(for: item) }
                .plainRow()
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollEdgeEffectStyle(.soft, for: .top)
            .overlay {
                VStack(spacing: 0) {
                    ListStatus(pager: pager, empty: seed == nil ? "Phát một bài để xem gợi ý." : "Chưa biết style của bài này.\nGắn thể loại để app tìm bài cùng thể loại trong thư viện.", isEmpty: pager.items.isEmpty)
                    if let seed, pager.items.isEmpty, !pager.loading {
                        Button("Gắn thể loại", systemImage: "tag") { store.dialog = .tag([seed]) }.buttonStyle(.pill)
                    }
                }
            }
        }
        .task(id: Key(uri: seed?.uri, ready: store.phase == .ready, tags: store.tagEdits)) {
            let client = store.client
            await pager.reset { offset in
                guard let client, let seed, offset == 0 else { return [] }
                return try await client.similar(to: seed)
            }
        }
    }
}

struct MiniPlayer: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    /// Cửa sổ nổi riêng, thay vì popover của icon trên menu bar.
    var floating = false
    var close: () -> Void = {}
    let openApp: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            NowPlaying(artwork: 60).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, floating ? 34 : 0)
            Scrubber()
            Transport()
            HStack {
                PlayerPicker()
                if store.player?.volume != nil { VolumeSlider() }
            }
            Button("Mở HA Music", action: openApp).buttonStyle(PillStyle(height: 28))
        }
        .padding(18).frame(width: 330)
        .overlay(alignment: .topTrailing) {
            if floating {
                Button("Đóng mini player", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(PillStyle(circle: true, height: 24)).help("Đóng (⌘W)")
                    .padding(12)
            }
        }
        .background {
            Backdrop(strength: 1.1).ignoresSafeArea()
                .contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
        }
        .modifier(MenuHost())
        .clipShape(.rect(cornerRadius: floating ? 24 : 0, style: .continuous))
        // popover vừa mở là macOS khoanh khung vào nút đầu tiên
        .focusEffectDisabled()
        .tint(store.accent(scheme))
    }
}
