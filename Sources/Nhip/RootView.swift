import NhipCore
import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebar.shown") private var showSidebar = true

    private var artworkURL: URL? { store.current?.artwork.flatMap { store.address?.imageURL($0, pixels: 160) } }

    var body: some View {
        ZStack {
            switch store.phase {
            case .signedOut: SignInView().transition(.opacity)
            case .connecting:
                VStack(spacing: 12) { Spinner(); Text("Đang kết nối…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background { Backdrop().ignoresSafeArea() }.transition(.opacity)
            case .ready, .offline: main.transition(.opacity)
            }
        }
        // mất kết nối rồi nối lại vẫn là cùng một màn
        .animation(.easeInOut(duration: 0.35), value: store.phase == .offline ? .ready : store.phase)
        // đủ chỗ cho sidebar, danh sách và hàng đợi cùng lúc
        .frame(minWidth: 1000, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .modifier(Dialogs())
        .modifier(MenuHost())
        .focusEffectDisabled(!store.keyboardFocus)
        .tint(store.accent(scheme))
        .font(.system(size: store.theme.fontSize))
        .task(id: artworkURL) {
            guard let artworkURL else { return withAnimation(.easeInOut(duration: 0.8)) { store.palette = nil } }
            let next = await ArtworkLoader.shared.palette(artworkURL)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.8)) { store.palette = next } }
        }
    }

    private var main: some View {
        @Bindable var store = store
        // màn Đang phát tự hiện hàng đợi, không dựng thêm một danh sách bên dưới
        let showQueue = store.showQueue && !store.showNowPlaying
        return ZStack {
        Backdrop()
        HStack(spacing: 0) {
            if showSidebar {
                Sidebar { showSidebar = false }
                    .frame(width: store.theme.sidebarWidth)
                    .overlay(alignment: .trailing) { ResizeHandle(width: $store.theme.sidebarWidth, range: 180...340, grows: 1) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            ContentPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: Header.height) }
                // nội dung tan dần trước khi chạm header, không có nền hay vạch kẻ
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(stops: [.init(color: .clear, location: 0.72), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                            .frame(height: Header.height + 4)
                        Color.black
                    }
                    .ignoresSafeArea()
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { PlayerBar() }
                .overlay(alignment: .bottom) { Toast().padding(.bottom, 96) }
                .overlay(alignment: .top) { Header(showSidebar: $showSidebar) }
            if showQueue {
                QueuePane()
                    .padding(.vertical, 8)
                    .frame(width: store.theme.queueWidth)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
                    .overlay(alignment: .leading) { ResizeHandle(width: $store.theme.queueWidth, range: 230...440, grows: -1) }
                    .padding([.vertical, .trailing], 10)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.28), value: showSidebar)
        .animation(.smooth(duration: 0.28), value: showQueue)
        .overlay {
            if store.showNowPlaying { NowPlayingPage().transition(Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: 48))) }
        }
        .animation(.smooth(duration: 0.35), value: store.showNowPlaying)
    }
}

/// Thanh trên cùng của app, thay toolbar hệ thống. Kéo chỗ trống để di chuyển cửa sổ.
struct Header: View {
    static let height: CGFloat = 58
    @Environment(Store.self) private var store
    @Binding var showSidebar: Bool
    @FocusState private var searching: Bool

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 10) {
            if !showSidebar {
                Button("Hiện thanh bên", systemImage: "sidebar.left") { showSidebar = true }
                    .labelStyle(.iconOnly).buttonStyle(.pillCircle).help("Hiện thanh bên")
                    // chừa chỗ cho ba nút của cửa sổ
                    .padding(.leading, 68)
            }
            Button("Quay lại", systemImage: "chevron.left") { store.back() }
                .labelStyle(.iconOnly).buttonStyle(.pillCircle).disabled(store.history.isEmpty).help("Quay lại (⌘[)")
            Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).allowsHitTesting(false)
                .contentTransition(.opacity).animation(Motion.page, value: title)
            Spacer(minLength: 8)
            search
            Button("Mini player", systemImage: "pip.enter") { store.openMini() }
                .labelStyle(.iconOnly).buttonStyle(.pillCircle).help("Chuyển sang mini player (⇧⌘M)")
        }
        .padding(.horizontal, 16).frame(height: Self.height)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true) }
        .onChange(of: store.query) { if !store.query.isEmpty, store.route != .search { store.go(.search) } }
        .onChange(of: store.focusSearch) { searching = true }
    }

    private var search: some View {
        @Bindable var store = store
        return HStack(spacing: 7) {
            ZStack {
                if store.searching { Spinner().scaleEffect(0.75).transition(.opacity.combined(with: .scale(scale: 0.6))) }
                else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary).transition(.opacity.combined(with: .scale(scale: 0.6))) }
            }
            .frame(width: 16)
            TextField("Tìm bài hát, album…", text: $store.query).textFieldStyle(.plain).focused($searching)
                .onExitCommand { store.query = ""; searching = false }
            if !store.query.isEmpty {
                Button("Xoá", systemImage: "xmark.circle.fill") { store.query = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .padding(.horizontal, 12).frame(height: 34).frame(minWidth: 130, maxWidth: searching || !store.query.isEmpty ? 300 : 230)
        .glassEffect(.regular, in: .capsule)
        .overlay { Capsule().strokeBorder(.tint, lineWidth: 1.5).opacity(searching ? 0.8 : 0) }
        .contentShape(.capsule).onTapGesture { searching = true }
        .animation(.snappy(duration: 0.25), value: searching)
        .animation(.snappy(duration: 0.2), value: store.query.isEmpty)
        .animation(.snappy(duration: 0.2), value: store.searching)
    }

    private var title: String {
        switch store.route {
        case .favorites: "Yêu thích"
        case .library(let kind): kind.label
        // trang đã có tên lớn bên dưới
        case .collection(let item): item.kindLabel
        case .similar: "Cùng style"
        case .search: "Tìm kiếm"
        }
    }
}

/// Mép kéo để đổi độ rộng cột trong lần chạy này; giá trị mặc định nằm ở theme.json.
struct ResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    let grows: Double
    @State private var start: Double?

    var body: some View {
        Color.clear.frame(width: 8).contentShape(.rect).pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged {
                    let from = start ?? width
                    start = from
                    width = min(max(from + $0.translation.width * grows, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in start = nil })
            .accessibilityHidden(true)
    }
}

struct Toast: View {
    @Environment(Store.self) private var store
    var body: some View {
        ZStack {
            if let message = store.message {
                Text(message).padding(.horizontal, 16).padding(.vertical, 9)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: store.message)
    }
}

struct Sidebar: View {
    @Environment(Store.self) private var store
    let hide: () -> Void
    @AppStorage("sidebar.liked") private var showLiked = true
    @AppStorage("sidebar.mine") private var showMine = true
    @AppStorage("sidebar.saved") private var showSaved = true
    @AppStorage("sidebar.system") private var showSystem = true
    @Namespace private var space

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
                Button("Ẩn thanh bên", systemImage: "sidebar.left", action: hide)
                    .labelStyle(.iconOnly).buttonStyle(.pillCircle).help("Ẩn thanh bên")
            }
            .padding(.trailing, 12).frame(height: Header.height)
            // danh sách cuộn bên dưới tràn lên vùng an toàn, che mất nút nếu không nằm trên nó
            .zIndex(1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    line("Yêu thích", "heart", .favorites(.track))
                    ForEach(MediaKind.allCases, id: \.self) { line($0.label, $0.symbol, .library($0)) }
                    group("Playlist yêu thích", store.playlists.filter { store.isLiked($0) && !$0.isSavedRadio }, $showLiked)
                    group("Playlist của tôi", others(.mine), $showMine, creates: true)
                    group("Đã lưu từ dịch vụ", others(.saved), $showSaved)
                    group("Mặc định, không xoá được", others(.system), $showSystem)
                }
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 16)
            }
            .animation(.snappy(duration: 0.28), value: store.route)
            // không để danh sách cuộn đè lên ba nút cửa sổ
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    Color.black
                }
            }
            UpdateButton()
        }
        .background(.primary.opacity(0.035))
    }

    private func others(_ origin: MediaItem.PlaylistOrigin) -> [MediaItem] {
        store.playlists.filter { $0.origin == origin && !store.isLiked($0) && !$0.isSavedRadio }
    }

    /// Các tab con của Yêu thích đều tính là mục Yêu thích.
    private func isOn(_ route: Route) -> Bool {
        if case .favorites = route, case .favorites = store.route { return true }
        return route == store.route
    }

    private func line(_ title: String, _ symbol: String, _ route: Route) -> some View {
        SidebarRow(isOn: isOn(route), space: space) { store.go(route) } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 26).foregroundStyle(.tint)
            Text(title).lineLimit(1)
        }
    }

    /// Nhóm của tôi luôn hiện để có chỗ tạo playlist đầu tiên.
    @ViewBuilder private func group(_ title: String, _ items: [MediaItem], _ shown: Binding<Bool>, creates: Bool = false) -> some View {
        if creates || !items.isEmpty {
            HStack(spacing: 4) {
                Button { withAnimation(.snappy(duration: 0.2)) { shown.wrappedValue.toggle() } } label: {
                    HStack(spacing: 5) {
                        Text(title).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(shown.wrappedValue ? 90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityValue(shown.wrappedValue ? "Đang mở" : "Đang gập")
                if creates {
                    Button { store.dialog = .create(adding: []) } label: { Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: 24, height: 22).contentShape(.rect) }
                        .buttonStyle(.plain).help("Playlist mới (⇧⌘N)").accessibilityLabel("Playlist mới")
                }
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 8).padding(.top, 14).padding(.bottom, 3)
            if shown.wrappedValue { ForEach(items, id: \.uri) { playlist($0) } }
        }
    }

    private func playlist(_ item: MediaItem) -> some View {
        SidebarRow(isOn: isOn(.collection(item)), space: space) { store.go(.collection(item)) } label: {
            Artwork(image: item.artwork, size: 26, symbol: "music.note.list", corner: 7, seed: item.name)
            Text(item.name).lineLimit(1)
            Spacer(minLength: 0)
            if item.origin == .system {
                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary).accessibilityLabel("Mặc định, không xoá được")
            }
        }
        .help(item.origin == .system ? "\(item.name)\nMusic Assistant tự tạo và tự cập nhật, không sửa hay xoá được." : item.name)
        .rightClickMenu { store.menu(for: item) }
    }
}

private struct SidebarRow<Label: View>: View {
    let isOn: Bool
    let space: Namespace.ID
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) { label }
                .fontWeight(isOn ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7).frame(height: 34)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                    // ô sáng trượt sang mục vừa chọn
                    if isOn { shape.fill(.tint.opacity(0.2)).matchedGeometryEffect(id: "on", in: space) }
                    else { shape.fill(.primary.opacity(hovering ? 0.06 : 0)).animation(Motion.hover, value: hovering) }
                }
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle()).onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension MediaKind {
    var label: String {
        switch self {
        case .track: "Bài hát"
        case .album: "Album"
        case .artist: "Nghệ sĩ"
        case .playlist: "Playlist"
        case .radio: "Radio"
        }
    }
    var symbol: String {
        switch self {
        case .track: "music.note"
        case .album: "square.stack"
        case .artist: "music.microphone"
        case .playlist: "music.note.list"
        case .radio: "dot.radiowaves.left.and.right"
        }
    }
}

extension MediaItem {
    /// Radio đã lưu là playlist trên server, nhưng với người dùng thì vẫn là radio.
    var kindLabel: String { isSavedRadio ? MediaKind.radio.label : kind?.label ?? "" }
    var symbol: String { isSavedRadio ? MediaKind.radio.symbol : kind?.symbol ?? "music.note" }
}
