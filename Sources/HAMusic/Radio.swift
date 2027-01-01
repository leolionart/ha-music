import HAMusicCore
import SwiftUI

/// Các bộ nhạc của trang Radio; giữ lại khi rời trang để quay lại thấy ngay.
@MainActor @Observable
final class MixShelf {
    private(set) var mixes: [Mix] = []
    /// Bài, album, nghệ sĩ… đã dùng để bắt đầu radio, mới nhất đứng đầu.
    private(set) var seeds: [MediaItem] = []
    private(set) var answered = false
    private(set) var error: String?
    private static let most = 12

    func clear() { mixes = []; seeds = []; answered = false; error = nil; Saved.radios = [] }

    func remember(_ seed: MediaItem) {
        seeds = Array(([seed] + seeds.filter { !$0.isSame(as: seed) }).prefix(Self.most))
        Saved.radios = Array(([seed.uri] + Saved.radios.filter { !seed.aliases.contains($0) }).prefix(Self.most))
    }

    func forget(_ seed: MediaItem) {
        withAnimation(Motion.list) { seeds.removeAll { $0.isSame(as: seed) } }
        Saved.radios.removeAll(where: seed.aliases.contains)
    }

    func load(_ store: Store) async {
        guard let client = store.client else { return }
        do {
            async let seeds = Self.find(Saved.radios, client)
            async let most = client.library(.track, filter: LibraryFilter(sort: .most, playedOnly: true))
            async let genres = Self.songs(of: client.genres(), client)
            var songs: [MediaItem] = []
            while true {
                let page = try await client.library(.track, offset: songs.count)
                songs += page
                if page.count < Client.pageSize { break }
            }
            let (heard, tagged, found) = (try await most, try await genres, await seeds)
            guard !Task.isCancelled, client === store.client else { return }
            func kept(_ list: [MediaItem]) -> [MediaItem] { list.filter { !store.isErased($0) } }
            mixes = Mix.build(songs: kept(songs), most: kept(heard), genres: tagged.map { ($0.name, kept($0.songs)) }, day: Mix.dayNumber(.now),
                              isLiked: store.isLiked, lastPlayed: store.lastPlayed)
            // radio vừa bắt đầu trong lúc tải thì đừng làm mất
            self.seeds = Saved.radios.compactMap { uri in (self.seeds + found).first { $0.aliases.contains(uri) } }
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        answered = true
    }

    /// Bài đã mất khỏi server thì bỏ qua.
    private static func find(_ uris: [String], _ client: Client) async -> [MediaItem] {
        var found: [MediaItem] = []
        for uri in uris { if let item = try? await client.item(uri: uri) { found.append(item) } }
        return found
    }

    private static func songs(of genres: [MediaItem], _ client: Client) async throws -> [(name: String, songs: [MediaItem])] {
        var all: [(name: String, songs: [MediaItem])] = []
        for genre in genres { all.append((genre.name, try await client.tracks(inGenre: genre, limit: Client.pageSize))) }
        return all
    }
}

extension Store {
    func play(_ mix: Mix, option: Client.PlayOption = .replace) { play(mix.tracks.filter { !isErased($0) }, option: option) }

    func menu(for mix: Mix) -> [MenuEntry] {
        [
            .action("Phát ngay", "play") { self.play(mix) },
            .action("Phát kế tiếp", "text.line.first.and.arrowtriangle.forward") { self.play(mix, option: .next) },
            .action("Thêm vào hàng đợi", "text.badge.plus") { self.play(mix, option: .add) },
            .divider,
            .action("Xem các bài", "list.bullet") { self.go(.mix(mix)) },
            .submenu("Thêm vào playlist", "music.note.list", addMenu(mix.tracks.filter { !isErased($0) })),
        ]
    }

    func menu(forSeed seed: MediaItem) -> [MenuEntry] {
        var list: [MenuEntry] = [
            .action("Phát ngay", "play") { self.startRadio(seed) },
            .action("Lưu radio này", "plus.circle") { self.saveRadio(seed) },
        ]
        if seed.kind == .track { list.append(.action("Xem bài cùng style", "sparkles") { self.go(.similar(seed)) }) }
        return list + [.divider, .action("Bỏ khỏi Radio của bạn", "minus.circle") { self.shelf.forget(seed) }]
    }
}

struct RadioPage: View {
    @Environment(Store.self) private var store
    @State private var settled = false

    private struct Key: Equatable { let ready: Bool; let scans, tags: Int }
    private var shelf: MixShelf { store.shelf }
    private var saved: [MediaItem] { store.playlists.filter(\.isSavedRadio) }
    private var isEmpty: Bool { shelf.mixes.isEmpty && shelf.seeds.isEmpty && saved.isEmpty }
    private var waiting: Bool { isEmpty && !shelf.answered && store.client != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if waiting { Skeleton(shape: .cards).padding(.horizontal, 24).padding(.top, 10) }
                if !shelf.seeds.isEmpty || !saved.isEmpty {
                    title("Radio của bạn")
                    grid {
                        ForEach(shelf.seeds, id: \.uri) { seed in
                            MixCard(title: seed.title, detail: seed.artistLine.isEmpty ? "Radio theo \(seed.kindLabel.lowercased())" : seed.artistLine,
                                    images: [seed.artwork].compactMap(\.self), play: { store.startRadio(seed) }, menu: { store.menu(forSeed: seed) })
                        }
                        ForEach(saved, id: \.uri) { radio in
                            MixCard(title: radio.title, detail: "Đã lưu, tự đổi bài", images: [radio.artwork].compactMap(\.self),
                                    play: { store.play([radio]) }, menu: { store.menu(for: radio) })
                        }
                    }
                }
                section("Dành cho bạn", .daily)
                section("Theo thể loại", .genre)
                section("Theo nghệ sĩ", .artist)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 20)
            // cùng hàng với tên nhóm đầu tiên
            .overlay(alignment: .topTrailing) {
                if !waiting {
                    MenuButton { store.newRadioMenu() } label: { Label("Lưu radio theo thể loại", systemImage: "plus") }.buttonStyle(.pill).padding(.trailing, 24).padding(.top, 10)
                }
            }
        }
        .overlay {
            if isEmpty, !waiting {
                Text(shelf.error ?? "Thư viện chưa đủ bài để dựng radio.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24)
            }
        }
        .settles($settled, isEmpty: shelf.mixes.isEmpty)
        .task(id: Key(ready: store.phase == .ready, scans: store.libraryScans, tags: store.tagEdits)) { await shelf.load(store) }
    }

    @ViewBuilder private func section(_ name: String, _ group: Mix.Group) -> some View {
        let mixes = shelf.mixes.filter { $0.group == group }
        if !mixes.isEmpty {
            title(name)
            grid {
                ForEach(mixes.enumerated().map { (index: $0.offset, mix: $0.element) }, id: \.mix.id) { index, mix in
                    MixCard(title: mix.title, detail: mix.detail, images: mix.covers, play: { store.play(mix) }, menu: { store.menu(for: mix) })
                        .reveal(index, settled: settled)
                }
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.title3.bold()).padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
    }

    private func grid(@ViewBuilder _ cards: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: store.theme.cardSize), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26, content: cards)
            .padding(.horizontal, 24)
    }
}

extension Mix {
    /// Bìa của bốn album đầu. File cùng album có mã ảnh riêng dù bìa giống hệt, nên phải so cả tên album.
    var covers: [ItemImage] {
        var found: [ItemImage] = [], albums: Set<String> = []
        for track in tracks {
            guard let image = track.artwork, !found.contains(image) else { continue }
            if let album = track.album?.name, !albums.insert(album).inserted { continue }
            found.append(image)
            if found.count == 4 { break }
        }
        return found
    }
}

/// Đủ bốn bìa thì ghép thành một ô vuông, thiếu thì dùng một bìa.
struct Collage: View {
    let images: [ItemImage]
    let size: CGFloat
    let corner: CGFloat
    let seed: String

    var body: some View {
        if images.count < 4 {
            Artwork(image: images.first, size: size, symbol: "dot.radiowaves.left.and.right", corner: corner, seed: seed)
        } else {
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            VStack(spacing: 0) {
                ForEach([0, 2], id: \.self) { row in
                    HStack(spacing: 0) { ForEach([row, row + 1], id: \.self) { Artwork(image: images[$0], size: size / 2, corner: 0) } }
                }
            }
            .clipShape(shape).overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
        }
    }
}

/// Bấm vào bìa là phát ngay, khác thẻ album và playlist.
private struct MixCard: View {
    @Environment(Store.self) private var store
    let title: String
    let detail: String
    let images: [ItemImage]
    let play: () -> Void
    let menu: () -> [MenuEntry]
    @State private var hovering = false

    var body: some View {
        let size = store.theme.cardSize
        VStack(alignment: .leading, spacing: 8) {
            Button(action: play) {
                Collage(images: images, size: size, corner: max(store.theme.cornerRadius, size * 0.07), seed: title)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(.black.opacity(hovering ? 0.75 : 0.45), in: .circle).padding(9)
                    }
                    .shadow(color: .black.opacity(hovering ? 0.35 : 0.18), radius: hovering ? 14 : 7, y: hovering ? 8 : 4)
                    .scaleEffect(hovering && !Motion.reduced ? 1.025 : 1)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle()).accessibilityLabel("Phát \(title)")
            HStack(alignment: .top, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Text(detail).font(.system(size: store.theme.fontSize - 1)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                MenuButton(entries: menu) { Image(systemName: "ellipsis").frame(width: 26, height: 22).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).opacity(hovering ? 1 : 0.4).accessibilityLabel("Thao tác với \(title)")
            }
        }
        .frame(width: size)
        .onHover { over in withAnimation(.smooth(duration: 0.2)) { hovering = over } }
        .rightClickMenu(menu)
    }
}

/// Các bài của một bộ.
struct MixPage: View {
    @Environment(Store.self) private var store
    let mix: Mix

    var body: some View {
        let tracks = mix.tracks.filter { !store.isErased($0) }
        TrackList(tracks: tracks, container: nil, header: AnyView(header(tracks))) {}
    }

    private func header(_ tracks: [MediaItem]) -> some View {
        HStack(spacing: 16) {
            Collage(images: mix.covers, size: 88, corner: 12, seed: mix.title)
            VStack(alignment: .leading, spacing: 3) {
                Text("Radio").font(.callout).foregroundStyle(.secondary)
                Text(mix.title).font(.title2.bold()).lineLimit(1)
                Text("\(tracks.count) bài · \(mix.group == .daily ? mix.detail : "trộn mới mỗi ngày")").foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Phát", systemImage: "play.fill") { store.play(mix) }.buttonStyle(.pillProminent)
            MenuButton { store.addMenu(tracks) } label: { Label("Thêm vào playlist", systemImage: "music.note.list") }.buttonStyle(.pill)
        }
        .controlSize(.large).padding(.horizontal, 8).padding(.vertical, 16)
    }
}
