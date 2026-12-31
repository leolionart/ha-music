import NhipCore
import SwiftUI

struct ContentPane: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Group {
                switch store.route {
                case .search: SearchPage()
                case .favorites(let kind): LibraryPage(kind: kind, favorite: true)
                case .library(let kind): LibraryPage(kind: kind, favorite: false)
                case .collection(let item): CollectionPage(item: item)
                case .similar(let item): SimilarPage(seed: item)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(page)
            .transition(Motion.turn(store.direction))
        }
        .animation(Motion.page, value: page)
    }

    /// Playlist đổi tên hay đổi ảnh vẫn là trang cũ, nên không so cả `route`.
    private var page: String {
        switch store.route {
        case .search: "search"
        case .favorites(let kind): "favorites/\(kind)"
        case .library(let kind): "library/\(kind)"
        case .collection(let item): "collection/\(item.uri)"
        case .similar(let item): "similar/\(item.uri)"
        }
    }
}

/// Danh sách tải dần từng trang khi cuộn tới cuối.
@MainActor @Observable
final class Pager {
    private(set) var items: [MediaItem] = []
    private(set) var loading = false
    private(set) var error: String?
    /// Đã có câu trả lời đầu tiên, dù là danh sách rỗng hay lỗi.
    private(set) var answered = false
    private var done = false
    private var generation = 0
    @ObservationIgnored private var fetch: ((Int) async throws -> [MediaItem])?

    func reset(_ fetch: @escaping (Int) async throws -> [MediaItem]) async {
        generation += 1
        self.fetch = fetch
        done = false
        loading = false
        await load(replacing: true)
    }

    /// Tải lại đúng số trang đang có, giữ nguyên chỗ đang cuộn.
    func refresh() async {
        guard let fetch, !loading else { return }
        let mine = generation
        var fresh: [MediaItem] = [], last = false
        repeat {
            guard let page = try? await fetch(fresh.count), mine == generation else { return }
            fresh += page
            last = page.count < Client.pageSize
        } while !last && fresh.count < items.count
        guard !loading else { return }
        items = fresh
        done = last
    }

    /// Chưa có gì để hiện và đang chờ server: hiện khung giữ chỗ.
    func isWaiting(_ store: Store) -> Bool { items.isEmpty && (loading || !answered && store.client != nil) }

    func more() async { if !done, !loading, error == nil { await load(replacing: false) } }

    private func load(replacing: Bool) async {
        guard let fetch else { return }
        let mine = generation
        loading = true
        error = nil
        do {
            let page = try await fetch(replacing ? 0 : items.count)
            guard mine == generation else { return }
            items = replacing ? page : items + page
            done = page.count < Client.pageSize
        } catch {
            guard mine == generation else { return }
            if replacing { items = [] }
            self.error = error.localizedDescription
        }
        loading = false
        answered = true
    }
}

struct LibraryPage: View {
    @Environment(Store.self) private var store
    let kind: MediaKind
    let favorite: Bool
    @State private var pager = Pager()
    @State private var radios: [MediaItem] = []
    @State private var filter: LibraryFilter
    @State private var erased = false
    @State private var width: CGFloat = 0

    init(kind: MediaKind, favorite: Bool) {
        self.kind = kind
        self.favorite = favorite
        _filter = State(initialValue: .saved(kind))
    }

    private struct Key: Equatable { let filter: LibraryFilter; var erased = false; let tags: Int; let ready: Bool; let playlists: [String] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if kind == .track {
                TrackList(tracks: shown, container: nil, header: AnyView(VStack(spacing: 0) {
                    topBar
                    if width >= 620, !shown.isEmpty { DateHeader(filter: $filter) }
                }), dates: width >= 620, wide: width >= 900, waiting: waiting) { await pager.more() }
            } else {
                CardGrid(items: shown, header: AnyView(cardHeader), waiting: waiting) { await pager.more() }
            }
        }
        .overlay { ListStatus(pager: pager, empty: emptyText, isEmpty: shown.isEmpty, waiting: waiting) }
        .task(id: Key(filter: filter, erased: erased, tags: filter.genre == nil ? 0 : store.tagEdits, ready: store.phase == .ready, playlists: kind == .playlist || kind == .radio ? store.playlists.map { $0.uri + $0.name } : [])) {
            guard let client = store.client else { return }
            let (kind, favorite, filter) = (kind, erased ? false : favorite ? true : nil, filter)
            await pager.reset { try await client.library(kind, favorite: favorite, filter: filter, offset: $0) }
        }
        .task(id: Key(filter: filter, tags: 0, ready: store.phase == .ready, playlists: kind == .radio ? store.playlists.map(\.uri) : [])) {
            guard kind == .radio, let client = store.client else { return }
            // radio đã lưu nằm trong playlist của server
            let list = try? await client.library(.playlist, favorite: favorite ? true : nil, filter: filter)
            if let list, !Task.isCancelled { radios = list.filter(\.isSavedRadio) }
        }
        .onChange(of: filter) { filter.save(kind) }
        .onChange(of: store.libraryScans) { Task { await pager.refresh() } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if DEBUG
        .onChange(of: Preview.erased) { erased = Preview.erased }
        #endif
    }

    private var waiting: Bool { shown.isEmpty && pager.isWaiting(store) }

    private var filterBar: some View {
        HStack(spacing: 8) {
            FilterButton(kind: kind, filter: $filter, erased: !favorite && store.canErase && (kind == .track || kind == .playlist) ? $erased : nil)
            if !favorite, kind != .radio {
                Button { store.scan() } label: {
                    if store.scanning { Spinner() } else { Label("Quét bài mới", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.pill).disabled(store.scanning).help("Bảo server tìm bài mới ngay")
                .accessibilityLabel(store.scanning ? "Đang quét bài mới" : "Quét bài mới")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
    }

    /// Đủ chỗ thì các thẻ của Yêu thích nằm cùng hàng với ô lọc, chật thì xuống hàng.
    @ViewBuilder private var topBar: some View {
        if favorite {
            let tabs = Segments(options: MediaKind.allCases.map { ($0, $0.label) }, selection: Binding(get: { kind }, set: { store.switchTab(.favorites($0)) })).fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { tabs.padding(.leading, 8); Spacer(minLength: 8); filterBar }
                VStack(alignment: .leading, spacing: 0) { tabs.padding(.leading, 8).padding(.top, 4); filterBar }
            }
        } else { HStack(spacing: 0) { filterBar; Spacer(minLength: 0) } }
    }

    private var cardHeader: some View {
        HStack {
            topBar
            Spacer(minLength: 0)
            if kind == .playlist {
                Button("Playlist mới", systemImage: "plus") { store.dialog = .create(adding: []) }.buttonStyle(.pill).padding(.trailing, 12)
            } else if kind == .radio, !favorite {
                MenuButton { store.newRadioMenu() } label: { Label("Radio mới", systemImage: "plus") }.buttonStyle(.pill).padding(.trailing, 12)
            }
        }
    }

    /// Bỏ thích ở đây thì bài biến mất ngay, không cần tải lại.
    private var shown: [MediaItem] {
        let all = (kind == .radio ? radios + pager.items : kind == .playlist ? pager.items.filter { !$0.isSavedRadio } : pager.items).filter { store.isErased($0) == erased }
        return favorite ? all.filter { store.likeOverride($0) != false } : all
    }

    private var emptyText: String {
        if erased { return "Chưa xoá mục nào." }
        if filter.genre != nil || filter.playedOnly { return "Không có mục nào khớp bộ lọc." }
        if kind == .radio, !favorite { return "Chưa có radio nào.\nBấm Radio mới để chọn thể loại, hoặc bấm chuột phải vào một bài rồi chọn Lưu radio." }
        return favorite ? "Bấm hình trái tim cạnh một mục để thêm vào đây." : "Thư viện chưa có \(kind.label.lowercased())."
    }
}

struct ListStatus: View {
    let pager: Pager
    let empty: String
    let isEmpty: Bool
    /// Danh sách đang hiện khung giữ chỗ thì không cần vòng xoay.
    var waiting = false

    var body: some View {
        ZStack {
            if isEmpty, !waiting {
                if pager.loading { Spinner() }
                else { Text(pager.error ?? empty).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).transition(.opacity) }
            }
        }
        .animation(.easeOut(duration: 0.25), value: isEmpty && !waiting)
    }
}

struct CollectionPage: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    @State private var pager = Pager()
    @State private var editing = false
    @State private var picked: Set<Int> = []
    @State private var narrow = false

    private struct Key: Equatable { let ready: Bool; let edits: Int }

    var body: some View {
        // playlist và album giữ đủ bài, vì server phát nguyên danh sách
        TrackList(tracks: item.kind == .artist ? pager.items.filter { !store.isErased($0) } : pager.items, container: item, header: AnyView(hero), picked: editing ? $picked : nil, waiting: pager.isWaiting(store)) { await pager.more() }
            .overlay { ListStatus(pager: pager, empty: item.isMyPlaylist ? "Chưa có bài nào. Bấm chuột phải vào một bài để thêm vào đây." : "Chưa có bài nào.", isEmpty: pager.items.isEmpty, waiting: pager.isWaiting(store)) }
            .overlay(alignment: .bottom) { if editing { editBar.padding(.bottom, 10).transition(.move(edge: .bottom).combined(with: .opacity)) } }
            .animation(.smooth(duration: 0.25), value: editing)
            .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
            .task(id: Key(ready: store.phase == .ready, edits: store.playlistEdits[item.uri] ?? 0)) {
                guard let client = store.client else { return }
                let item = item
                picked = []
                await pager.reset { try await client.tracks(in: item, offset: $0) }
            }
            .onExitCommand { editing = false; picked = [] }
            #if DEBUG
            .onChange(of: Preview.editing) { editing = Preview.editing; picked = [1, 3] }
            #endif
    }

    private var chosen: [MediaItem] { pager.items.filter { $0.position.map(picked.contains) ?? false } }

    private var editBar: some View {
        ViewThatFits(in: .horizontal) { editTools(short: false); editTools(short: true).labelStyle(.iconOnly) }
    }

    private func editTools(short: Bool) -> some View {
        HStack(spacing: 8) {
            Text(short ? "\(picked.count) bài" : picked.isEmpty ? "Bấm để chọn, kéo để sắp xếp" : "Đã chọn \(picked.count) bài").monospacedDigit().lineLimit(1).fixedSize()
            Button(picked.count == pager.items.count ? "Bỏ chọn" : "Chọn tất cả") {
                picked = picked.count == pager.items.count ? [] : Set(pager.items.compactMap(\.position))
            }
            .buttonStyle(PillStyle(height: 30))
            MenuButton { store.addMenu(chosen) } label: { Label("Thêm vào playlist", systemImage: "music.note.list") }.buttonStyle(PillStyle(height: 30)).disabled(picked.isEmpty)
            Button("Bỏ khỏi playlist", systemImage: "trash") { store.remove(chosen, from: item) }.buttonStyle(PillStyle(height: 30)).disabled(picked.isEmpty)
            Button("Xong") { editing = false; picked = [] }.buttonStyle(PillStyle(prominent: true, height: 30))
        }
        .padding(.leading, 18).padding([.vertical, .trailing], 7)
        .glassEffect(.regular, in: .capsule).shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: narrow ? 20 : 28) {
            GlowArtwork(image: item.artwork ?? pager.items.first?.artwork, size: narrow ? 140 : 190, symbol: item.symbol, spread: 1.72)
            VStack(alignment: .leading, spacing: 8) {
                Text(item.kindLabel).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Text(item.title).font(.system(size: narrow ? 26 : 34, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                if !item.subtitle.isEmpty { Text(item.subtitle).font(.title3).foregroundStyle(.secondary).lineLimit(1) }
                GlassEffectContainer {
                    HStack(spacing: 10) {
                        Button { store.play([item]) } label: { Label("Phát", systemImage: "play.fill") }
                            .buttonStyle(.pillProminent)
                        Button { store.toggleLike(item) } label: {
                            Heart(item: item, idle: AnyShapeStyle(.primary))
                        }
                        .buttonStyle(.pillCircle).accessibilityLabel(store.isLiked(item) ? "Bỏ thích" : "Thích")
                        if item.kind != .radio, !item.isDynamic {
                            Button { store.startRadio(item) } label: { Image(systemName: "dot.radiowaves.left.and.right") }
                                .buttonStyle(.pillCircle).help("Radio: phát nhạc cùng style").accessibilityLabel("Radio cùng style")
                        }
                        if item.isMyPlaylist {
                            Button { editing.toggle(); picked = [] } label: { Image(systemName: "checklist") }
                                .buttonStyle(.pillCircle).disabled(pager.items.isEmpty).help("Chọn, sắp xếp, bỏ bài").accessibilityLabel("Sửa danh sách bài")
                        }
                        MenuButton { store.menu(for: item) } label: { Image(systemName: "ellipsis") }
                            .buttonStyle(.pillCircle).accessibilityLabel("Thao tác khác")
                    }
                    .controlSize(.large)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 56)
    }
}

/// Bài cùng style do nguồn nhạc của bài gốc gợi ý.
struct SimilarPage: View {
    @Environment(Store.self) private var store
    let seed: MediaItem
    @State private var pager = Pager()

    var body: some View {
        TrackList(tracks: pager.items.filter { !store.isErased($0) }, container: nil, header: AnyView(header), waiting: pager.isWaiting(store)) {}
            .overlay { ListStatus(pager: pager, empty: "Chưa biết style của bài này.\nGắn thể loại để app tìm bài cùng thể loại trong thư viện.", isEmpty: pager.items.isEmpty, waiting: pager.isWaiting(store)) }
            .task(id: [store.phase == .ready ? 1 : 0, store.tagEdits]) {
                guard let client = store.client else { return }
                let seed = seed
                await pager.reset { $0 == 0 ? try await client.similar(to: seed) : [] }
            }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Artwork(image: seed.artwork, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text("Cùng style với").font(.callout).foregroundStyle(.secondary)
                Text(seed.title).font(.title2.bold()).lineLimit(1)
                Text(seed.artistLine).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Gắn thể loại", systemImage: "tag") { store.dialog = .tag([seed]) }.buttonStyle(.pill)
            Button("Phát radio", systemImage: "dot.radiowaves.left.and.right") { store.startRadio(seed) }.buttonStyle(.pillProminent)
            MenuButton { store.addMenu(pager.items) } label: { Label("Thêm vào playlist", systemImage: "music.note.list") }.buttonStyle(.pill).disabled(pager.items.isEmpty)
        }
        .controlSize(.large).padding(.horizontal, 8).padding(.vertical, 16)
    }
}

struct SearchPage: View {
    @Environment(Store.self) private var store
    @State private var results: SearchResults?
    @State private var error: String?
    @State private var tube = Tube.idle
    @State private var settled = false

    /// Kết quả tìm riêng trên YouTube Music: tự tìm khi thư viện không có bài nào, còn lại chờ bấm nút.
    private enum Tube { case idle, loading, found([MediaItem]), missing, failed(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let results {
                List {
                    youTube
                    section("Bài hát", results.tracks.filter { !isInTube($0) }) {
                        if case .idle = tube {
                            Button("Tìm trên YouTube", systemImage: "play.rectangle") { Task { await searchTube(store.query) } }
                                .buttonStyle(.pill).help("Tìm thêm bài trên YouTube Music")
                        }
                    }
                    section("Nghệ sĩ", results.artists)
                    section("Album", results.albums)
                    section("Playlist", results.playlists)
                    section("Radio", results.radio)
                }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollEdgeEffectStyle(.soft, for: .top)
                // kết quả của từ khoá cũ mờ đi trong lúc chờ
                // chỉ độ mờ có hiệu ứng, nếu không các dòng cũ và mới bay đè lên nhau
                .animation(.easeInOut(duration: 0.2)) { $0.opacity(store.searching ? 0.5 : 1) }
            } else if isWaiting {
                Skeleton().padding(.horizontal, 12).padding(.top, 14)
                Spacer(minLength: 0)
            } else {
                Spacer()
            }
        }
        // thiếu khung này thì lớp chữ bên dưới không có chỗ để hiện
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .settles($settled, isEmpty: results == nil)
        .overlay {
            if isWaiting { EmptyView() }
            else if let error { Text(error).foregroundStyle(.secondary) }
            else if store.query.isEmpty { Text("Gõ vào ô tìm kiếm phía trên.").foregroundStyle(.secondary) }
        }
        .task(id: store.query) {
            let query = store.query.trimmingCharacters(in: .whitespaces)
            guard query.count > 1, let client = store.client else { results = nil; error = nil; tube = .idle; store.searching = false; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            store.searching = true
            do {
                let found = try await client.search(query)
                guard !Task.isCancelled else { return }
                results = found
                error = nil
                tube = .idle
                store.searching = false
                if !found.tracks.contains(where: { $0.provider == "library" && !store.isErased($0) }) { await searchTube(query, auto: true) }
            } catch {
                guard !Task.isCancelled else { return }
                results = nil
                self.error = error.localizedDescription
            }
            store.searching = false
        }
        .onDisappear { store.searching = false }
    }

    /// Tính cả lúc chờ gõ xong, để trang không trống một nhịp trước khi tìm.
    private var isWaiting: Bool {
        results == nil && error == nil && store.client != nil && store.query.trimmingCharacters(in: .whitespaces).count > 1
    }

    /// Bài của YouTube Music lẫn trong kết quả chung thì chỉ hiện ở danh sách riêng.
    private func isInTube(_ item: MediaItem) -> Bool {
        guard item.provider != "library", case .found(let found) = tube else { return false }
        return found.contains(where: item.isSame)
    }

    private func searchTube(_ text: String, auto: Bool = false) async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard let client = store.client else { return }
        tube = .loading
        let answer: Tube
        do { answer = try await client.searchTracks(query).map(Tube.found) ?? .missing }
        catch { answer = .failed(error.localizedDescription) }
        // đã gõ từ khoá khác trong lúc chờ
        guard query == store.query.trimmingCharacters(in: .whitespaces) else { return }
        // chưa nối YouTube mà dịch vụ khác đã có bài thì không nhắc
        if auto, case .missing = answer, results?.tracks.isEmpty == false { tube = .idle } else { tube = answer }
    }

    @ViewBuilder private var youTube: some View {
        let browser = Button("Mở youtube.com", systemImage: "arrow.up.right") {
            NSWorkspace.shared.open(Client.youTubePage(store.query.trimmingCharacters(in: .whitespaces)))
        }.buttonStyle(.pill).help("Mở kết quả trong trình duyệt")
        switch tube {
        case .idle: EmptyView()
        case .loading: note("Đang tìm trên YouTube Music…") { Spinner() }
        case .found(let items) where items.contains { !store.isErased($0) }: section("Trên YouTube Music", items) { browser }
        case .found: note("YouTube Music cũng không có “\(store.query)”.") { browser }
        case .missing: note("Music Assistant chưa nối YouTube Music.\nNối xong mới tìm và phát được tại đây; cần tài khoản Premium.") { browser }
        case .failed(let reason): note("Không tìm được trên YouTube Music: \(reason)") { browser }
        }
    }

    private func note(_ text: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                if results?.tracks.isEmpty == true { Text("Không có bài hát nào cho “\(store.query)”.").fontWeight(.semibold) }
                Text(text).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 8).padding(.vertical, 14).plainRow()
    }

    private func section(_ title: String, _ all: [MediaItem]) -> some View { section(title, all) { EmptyView() } }

    @ViewBuilder private func section(_ title: String, _ all: [MediaItem], @ViewBuilder trailing: () -> some View) -> some View {
        let items = all.filter { !store.isErased($0) }
        if !items.isEmpty {
            // không dùng Section: tiêu đề dính của List kéo theo một vạch kẻ dưới header
            HStack { Text(title).font(.title3.bold()); Spacer(minLength: 0); trailing() }
                .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4).reveal(0, settled: settled).plainRow()
            Group {
                // mã dòng phải khác nhau giữa các nhóm, trùng thì List giữ lại dòng cũ khi danh sách đổi
                ForEach(items.enumerated().map { (id: "\(title)/\($0.offset)/\($0.element.uri)", index: $0.offset, item: $0.element) }, id: \.id) { _, index, item in
                    ItemRow(item: item, showsAlbum: false) {
                        if item.kind == .track || item.kind == .radio { store.play([item]) } else { store.go(.collection(item)) }
                    }
                    .reveal(index + 1, settled: settled)
                    .plainRow()
                }
            }
        }
    }
}

extension View {
    func plainRow() -> some View {
        listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
    }
}

struct TrackList: View {
    @Environment(Store.self) private var store
    let tracks: [MediaItem]
    let container: MediaItem?
    var header: AnyView?
    /// Khác nil là đang sửa playlist: bấm để chọn, kéo để sắp xếp.
    var picked: Binding<Set<Int>>?
    /// Hiện ngày thêm và lần nghe gần nhất; khi đó cột album chỉ còn chỗ nếu cửa sổ rộng.
    var dates = false
    var wide = true
    var waiting = false
    let more: () async -> Void
    @State private var settled = false

    /// Trong thư viện mỗi dòng mang mã của bài, để bài vừa bỏ thích thu lại đúng chỗ. Playlist có thể chứa một bài nhiều lần nên theo vị trí.
    private var rows: [(id: String, index: Int)] {
        guard container == nil else { return tracks.indices.map { ("\($0)", $0) } }
        var seen: [String: Int] = [:]
        return tracks.enumerated().map { index, track in
            let times = seen[track.uri, default: 0]
            seen[track.uri] = times + 1
            return (times == 0 ? track.uri : "\(track.uri)#\(times)", index)
        }
    }

    var body: some View {
        // List tái sử dụng dòng nên RAM không tăng theo độ dài danh sách
        List {
            header?.plainRow()
            if waiting { Skeleton().plainRow() }
            ForEach(rows, id: \.id) { _, index in
                row(index)
                    .reveal(index, settled: settled)
                    .plainRow()
                    .onAppear { if index == tracks.count - 20 || index == tracks.count - 1 { Task { await more() } } }
            }
            .onMove(perform: picked == nil ? nil : { from, to in
                guard let container, let first = from.first, from.count == 1 else { return }
                // `to` là khe chèn trước khi lấy bài ra
                store.move(tracks[first], to: to > first ? to : to + 1, in: container)
            })
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .environment(\.defaultMinListRowHeight, 20)
        .settles($settled, isEmpty: tracks.isEmpty)
    }

    @ViewBuilder private func row(_ index: Int) -> some View {
        let track = tracks[index]
        if let picked, let position = track.position {
            PickRow(item: track, isPicked: picked.wrappedValue.contains(position))
                .onTapGesture { picked.wrappedValue.formSymmetricDifference([position]) }
        } else {
            ItemRow(item: track, showsAlbum: store.theme.showAlbumColumn && container?.kind != .album && (wide || !dates), dates: dates,
                    playlist: container?.isMyPlaylist == true ? container : nil, count: tracks.count) {
                store.play(track, at: index, of: tracks, in: container)
            }
        }
    }
}

struct PickRow: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    let isPicked: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            if store.theme.artworkSize > 0 { Artwork(image: item.artwork, size: store.theme.artworkSize) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium).lineLimit(1)
                Text(item.subtitle).font(.system(size: store.theme.fontSize - 2)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8).frame(height: store.theme.rowHeight)
        .background(isPicked ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// Chỉ hiện với nhạc lossless trở lên: viền là lossless, vàng đặc là Hi-Res. Rê chuột để xem định dạng.
struct QualityBadge: View {
    @Environment(\.colorScheme) private var scheme
    let format: AudioFormat?
    var size: CGFloat = 12

    var body: some View {
        if let format, let quality = format.quality {
            let hiRes = quality == .hiRes
            let gold = scheme == .dark ? Color(red: 1, green: 0.82, blue: 0.42) : Color(red: 0.68, green: 0.45, blue: 0)
            Image(systemName: hiRes ? "waveform.circle.fill" : "waveform.circle")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hiRes ? AnyShapeStyle(gold) : AnyShapeStyle(.secondary))
                .help("\(hiRes ? "Hi-Res Lossless" : "Lossless"): \(format.detail)")
                .accessibilityLabel("\(hiRes ? "Hi-Res" : "Lossless"), \(format.detail)")
        }
    }
}

struct ItemRow: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    let showsAlbum: Bool
    var dates = false
    var playlist: MediaItem?
    var count = 0
    let open: () -> Void
    @State private var hovering = false
    private var opensPage: Bool { item.kind != .track && item.kind != .radio }

    var body: some View {
        let theme = store.theme
        let isCurrent = store.current?.media.map(item.isSame) ?? false
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if theme.artworkSize > 0 {
                        Artwork(image: item.artwork, size: theme.artworkSize, symbol: item.symbol)
                            .overlay {
                                if hovering || isCurrent {
                                    RoundedRectangle(cornerRadius: min(theme.cornerRadius, theme.artworkSize / 2), style: .continuous).fill(.black.opacity(0.45))
                                    Image(systemName: hovering ? opensPage ? "chevron.right" : "play.fill" : "waveform")
                                        .foregroundStyle(.white).font(.system(size: theme.artworkSize * 0.38))
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title).fontWeight(.medium).lineLimit(1).foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            QualityBadge(format: item.bestFormat)
                        }
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle).font(.system(size: theme.fontSize - 2)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if showsAlbum {
                        Text(item.album?.name ?? "").foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(scale: 0.985))
            if dates {
                DateText(date: item.addedAt, empty: "")
                DateText(date: store.lastPlayed(item), empty: "Chưa nghe")
            }
            LikeButton(item: item).opacity(hovering || store.isLiked(item) ? 1 : 0.3)
            if let duration = item.duration, duration > 0 {
                Text(clock(duration)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7).frame(width: 48, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: theme.rowHeight)
        .background(isCurrent ? AnyShapeStyle(.tint.opacity(0.14)) : hovering ? AnyShapeStyle(.primary.opacity(0.07)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 10, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.list, value: isCurrent)
        .rightClickMenu { store.menu(for: item, in: playlist, count: count) }
    }
}

private let dateWidth: CGFloat = 84

struct DateText: View {
    let date: Date?
    let empty: String

    var body: some View {
        Text(date.map(Self.short) ?? empty).monospacedDigit().lineLimit(1)
            .foregroundStyle(date == nil ? .tertiary : .secondary).frame(width: dateWidth, alignment: .leading)
            .help(date.map { $0.formatted(.dateTime.day().month().year().hour().minute().locale(Locale(identifier: "vi"))) } ?? "")
    }

    static func short(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Hôm nay" }
        if Calendar.current.isDateInYesterday(date) { return "Hôm qua" }
        let c = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: date)
        return String(format: "%02d/%02d/%02d", c.day!, c.month!, c.year! % 100)
    }
}

/// Tên hai cột ngày, bấm để sắp xếp theo cột đó.
struct DateHeader: View {
    @Binding var filter: LibraryFilter

    var body: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            title("Ngày thêm", .added)
            title("Nghe gần nhất", .recent)
            // chừa chỗ nút tim và thời lượng cho thẳng cột
            Color.clear.frame(width: 26 + 12 + 48, height: 1)
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func title(_ text: String, _ sort: LibraryFilter.Sort) -> some View {
        let on = filter.sort == sort
        return Button { filter.sort = sort } label: {
            Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: dateWidth, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain).help("Sắp xếp theo \(text.lowercased())").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct LikeButton: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    var size: CGFloat = 13

    var body: some View {
        let liked = store.isLiked(item)
        Button { store.toggleLike(item) } label: {
            Heart(item: item, size: size)
                .frame(width: 26, height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(liked ? "Bỏ thích" : "Thích")
        .accessibilityLabel(liked ? "Bỏ thích \(item.name)" : "Thích \(item.name)")
    }
}

struct CardGrid: View {
    @Environment(Store.self) private var store
    let items: [MediaItem]
    var header: AnyView?
    var waiting = false
    let more: () async -> Void
    @State private var settled = false

    var body: some View {
        let size = store.theme.cardSize
        ScrollView {
            header.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            ZStack(alignment: .top) {
                if waiting { Skeleton(shape: .cards).padding(.horizontal, 24).padding(.top, 10).transition(.opacity) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                    ForEach(items.indices, id: \.self) { index in
                        Card(item: items[index], size: size)
                            .reveal(index, settled: settled)
                            .onAppear { if index == items.count - 1 { Task { await more() } } }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 20)
            }
            .animation(.easeOut(duration: 0.25), value: waiting)
        }
        .settles($settled, isEmpty: items.isEmpty)
    }
}

struct Card: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    let size: CGFloat
    @State private var hovering = false

    var body: some View {
        let isArtist = item.kind == .artist
        VStack(alignment: .leading, spacing: 8) {
            Button { item.kind == .radio ? store.play([item]) : store.go(.collection(item)) } label: {
                Artwork(image: item.artwork, size: size, symbol: item.symbol,
                        corner: isArtist ? size / 2 : max(store.theme.cornerRadius, size * 0.07),
                        seed: item.kind == .playlist ? item.name : nil)
                    .shadow(color: .black.opacity(hovering ? 0.35 : 0.18), radius: hovering ? 14 : 7, y: hovering ? 8 : 4)
                    .scaleEffect(hovering && !Motion.reduced ? 1.025 : 1)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle()).accessibilityLabel(item.name)
            .overlay(alignment: .bottomTrailing) {
                if hovering {
                    Button { store.play([item]) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(PillStyle(circle: true, height: 38)).padding(10)
                        .accessibilityLabel("Phát \(item.name)").transition(Motion.reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.7)))
                }
            }
            HStack(alignment: .top, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    Text(item.subtitle).font(.system(size: store.theme.fontSize - 1)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                LikeButton(item: item).opacity(hovering || store.isLiked(item) ? 1 : 0.3)
            }
        }
        .frame(width: size)
        .onHover { over in withAnimation(.smooth(duration: 0.2)) { hovering = over } }
        .rightClickMenu { store.menu(for: item) }
    }
}
