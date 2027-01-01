import HAMusicCore
import SwiftUI

/// Hộp thoại cần hỏi tên hoặc xác nhận.
enum Dialog {
    case create(adding: [MediaItem])
    case rename(MediaItem)
    case delete(MediaItem)
    case erase(MediaItem)
    case saveQueue
    case clearQueue
    case update(Release)
    case tag([MediaItem])
    case folders
}

extension MediaItem {
    /// Sửa được nội dung và tên.
    var isMyPlaylist: Bool { origin == .mine && provider == "library" }
}

extension Store {
    var myPlaylists: [MediaItem] { playlists.filter(\.isMyPlaylist) }

    // MARK: Playlist

    func add(_ items: [MediaItem], to playlist: MediaItem) {
        // server có thể xếp hàng việc này vài giây
        show("Đang thêm vào \(playlist.name)…", seconds: 60)
        perform { [weak self] in
            try await $0.add(items.map(\.uri), toPlaylist: playlist)
            self?.show("Đã thêm vào \(playlist.name).")
            self?.playlistChanged(playlist)
        }
    }

    func createPlaylist(_ name: String, adding items: [MediaItem]) {
        perform { [weak self] in
            let playlist = try await $0.createPlaylist(name)
            self?.reloadPlaylists()
            if items.isEmpty { self?.go(.collection(playlist)) } else { self?.add(items, to: playlist) }
        }
    }

    func rename(_ playlist: MediaItem, to name: String) {
        perform { [weak self] in
            try await $0.rename(playlist, to: name)
            self?.reloadPlaylists()
        }
    }

    func delete(_ playlist: MediaItem) {
        perform { [weak self] in
            if $0.canErase { try await $0.erase(playlist) } else { try await $0.removeFromLibrary(playlist) }
            self?.setErased(playlist, true)
            self?.forget(playlist)
            self?.reloadPlaylists()
            self?.show("Đã xoá \(playlist.title).")
        }
    }

    /// Xoá một bài khỏi thư viện và mọi playlist sửa được. `files` là các file nhạc cần xoá hẳn khỏi ổ mạng.
    func erase(_ track: MediaItem, files: [URL] = []) {
        show("Đang xoá \(track.title)…", seconds: 60)
        perform { [weak self] client in
            try await client.erase(track)
            self?.setErased(track, true)
            var failed: [String] = []
            for playlist in self?.myPlaylists ?? [] {
                do { if try await client.drop(track, fromPlaylist: playlist) { self?.playlistChanged(playlist) } } catch { failed.append(playlist.name) }
            }
            if !files.isEmpty {
                do { try await Task.detached { for file in files { try MusicFolder.delete(file) } }.value } catch {
                    self?.show("Đã ẩn \(track.title), nhưng không xoá được file: \(error.localizedDescription)", seconds: 10)
                    return
                }
                // file đã mất hết thì bỏ luôn bản ghi; còn nguồn khác thì giữ dấu để bài không hiện lại
                if track.isOnlyFiles, track.provider == "library", files.count == track.files.count { try await client.removeFromLibrary(track) }
            }
            self?.show(failed.isEmpty ? "Đã xoá \(track.title)." : "Đã xoá \(track.title), nhưng chưa bỏ được khỏi \(failed.joined(separator: ", ")).")
        }
    }

    func restore(_ item: MediaItem) {
        perform { [weak self] in
            try await $0.restore(item)
            self?.setErased(item, false)
            if item.kind == .playlist { self?.reloadPlaylists() }
            self?.show("Đã khôi phục \(item.title).")
        }
    }

    func remove(_ tracks: [MediaItem], from playlist: MediaItem) {
        show("Đang bỏ khỏi \(playlist.name)…", seconds: 60)
        perform { [weak self] in
            // tải lại cả khi lỗi: thứ tự trên màn hình có thể đã cũ
            defer { self?.playlistChanged(playlist) }
            try await $0.remove(tracks, fromPlaylist: playlist)
            self?.show(tracks.count == 1 ? "Đã bỏ khỏi \(playlist.name)." : "Đã bỏ \(tracks.count) bài khỏi \(playlist.name).")
        }
    }

    func move(_ track: MediaItem, to position: Int, in playlist: MediaItem) {
        perform { [weak self] in
            defer { self?.playlistChanged(playlist) }
            try await $0.move(track, to: position, inPlaylist: playlist)
        }
    }

    func saveQueue(as name: String) {
        guard let id = queue?.id else { return }
        perform { [weak self] in
            try await $0.run("player_queues/save_as_playlist", ["queue_id": id, "name": name])
            self?.reloadPlaylists()
            self?.show("Đã lưu hàng đợi thành \(name).")
        }
    }

    // MARK: Hàng đợi

    func clearQueue() {
        guard let id = queue?.id else { return }
        perform { try await $0.run("player_queues/clear", ["queue_id": id]) }
    }

    /// Đưa bài lên ngay sau bài đang phát.
    func playNext(_ item: QueueItem) {
        guard let id = queue?.id else { return }
        perform { try await $0.run("player_queues/move_item", ["queue_id": id, "queue_item_id": item.id, "pos_shift": 0]) }
    }

    /// Chuyển nhạc sang loa khác, phát tiếp đúng chỗ đang nghe.
    func transfer(to player: Player) {
        guard let id = queue?.id else { return }
        perform { [weak self] in
            try await $0.run("player_queues/transfer", ["source_queue_id": id, "target_queue_id": player.id])
            self?.select(player)
        }
    }

    // MARK: Gợi ý

    /// Radio từ một bài, album, nghệ sĩ hay playlist. Bài đang phát được giữ nguyên nếu radio dựng từ chính nó.
    func startRadio(_ seed: MediaItem) {
        guard let id = queue?.id ?? playerId else { return show("Chưa chọn loa.") }
        let keepsSong = isPlaying && current?.media.map(seed.isSame) == true
        show("Đang tìm nhạc cùng style với \(seed.name)…", seconds: 60)
        perform { [weak self] in
            guard let source = try await $0.radioSeed(for: seed) else { self?.show(Self.noStyle, seconds: 6); return }
            try await $0.play([Client.radioURI(source)], on: id, option: keepsSong ? .replaceNext : .replace)
            self?.shelf.remember(seed)
            self?.show(source.isBroadGenre ? Self.broadStyle : "Radio theo \(seed.name) đã sẵn sàng.", seconds: source.isBroadGenre ? 8 : 4)
        }
    }

    static let broadStyle = "Chưa biết style của bài này nên radio trộn khá rộng. Gắn thể loại cho bài để đúng gu hơn."
    static let noStyle = "Chưa biết style của bài này. Bấm chuột phải vào bài, chọn Gắn thể loại."

    func saveRadio(_ seed: MediaItem) {
        show("Đang lưu radio…", seconds: 60)
        perform { [weak self] in
            guard let source = try await $0.radioSeed(for: seed) else { self?.show(Self.noStyle, seconds: 6); return }
            try await $0.saveRadio(source)
            self?.reloadPlaylists()
            self?.show("Đã lưu radio \(source.title) vào mục Radio.")
        }
    }

    func setAutoplay(_ on: Bool) {
        guard let queue else { return }
        perform {
            // server không cho bật khi đang lặp
            if on, queue.repeatMode != "off" { try await $0.run("player_queues/repeat", ["queue_id": queue.id, "repeat_mode": "off"]) }
            try await $0.run("player_queues/autoplay", ["queue_id": queue.id, "autoplay_enabled": on])
        }
    }

    // MARK: Khác

    func open(_ ref: ItemRef) {
        guard let uri = ref.uri else { return }
        perform { [weak self] in let item = try await $0.item(uri: uri); self?.go(.collection(item)) }
    }

    func saveToLibrary(_ item: MediaItem) {
        perform { [weak self] in
            try await $0.run("music/library/add_item", ["item": item.uri])
            self?.show("Đã lưu vào thư viện.")
        }
    }
}

/// Hộp thoại vẽ trong app, phủ lên cả màn Đang phát.
struct Dialogs: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                if let dialog = store.dialog {
                    Color.black.opacity(0.28).contentShape(.rect).onTapGesture { store.dialog = nil }
                    Group {
                        switch dialog {
                        case .tag(let items): TagPanel(items: items)
                        case .erase(let track): ErasePanel(track: track)
                        case .folders: FoldersPanel()
                        default: DialogPanel(dialog: dialog)
                        }
                    }
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .ignoresSafeArea()
            .animation(.snappy(duration: 0.22), value: store.dialog != nil)
        }
    }
}

private struct DialogPanel: View {
    @Environment(Store.self) private var store
    let dialog: Dialog
    @State private var name = ""
    @FocusState private var typing: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isUpdate: Bool { if case .update = dialog { true } else { false } }
    private var needsName: Bool {
        switch dialog {
        case .create, .rename, .saveQueue: true
        case .delete, .erase, .clearQueue, .update, .tag, .folders: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if needsName { TextField("Tên playlist", text: $name).focused($typing).inputBox().onSubmit(confirm) }
            HStack(spacing: 10) {
                Spacer()
                Button(isUpdate ? "Để sau" : "Huỷ") { store.dialog = nil }.buttonStyle(.pill)
                if needsName {
                    Button(action, action: confirm).buttonStyle(.pillProminent).disabled(clean.isEmpty)
                } else if case .update = dialog {
                    Button(action, action: confirm).buttonStyle(.pillProminent)
                } else {
                    Button(action, role: .destructive, action: confirm).buttonStyle(.pill)
                }
            }
            .padding(.top, 4)
        }
        .padding(22).frame(width: 360)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 30, y: 14)
        .onAppear {
            if case .rename(let playlist) = dialog { name = playlist.name }
            typing = needsName
        }
        .onKeys { event in
            // Return không xoá gì cả: hộp xác nhận xoá phải bấm chuột
            if event.keyCode == 53 { store.dialog = nil; return true }
            return !needsName && [36, 76, 49].contains(event.keyCode)
        }
        .accessibilityAddTraits(.isModal)
    }

    private func confirm() {
        guard !needsName || !clean.isEmpty else { return }
        store.dialog = nil
        switch dialog {
        case .create(let items): store.createPlaylist(clean, adding: items)
        case .rename(let playlist): store.rename(playlist, to: clean)
        case .saveQueue: store.saveQueue(as: clean)
        case .delete(let playlist): store.delete(playlist)
        case .clearQueue: store.clearQueue()
        case .update(let release): store.install(release)
        case .tag, .erase, .folders: break
        }
    }

    private var title: String {
        switch dialog {
        case .create: "Playlist mới"
        case .rename: "Đổi tên playlist"
        case .delete(let item): "Xoá “\(item.title)”?"
        case .saveQueue: "Lưu hàng đợi thành playlist"
        case .clearQueue: "Xoá hàng đợi?"
        case .update(let release): "Cập nhật lên HA Music \(release.version)?"
        case .tag, .erase, .folders: ""
        }
    }

    private var detail: String? {
        switch dialog {
        case .create(let items) where !items.isEmpty:
            items.count == 1 ? "“\(items[0].name)” sẽ được thêm vào." : "\(items.count) mục đã chọn sẽ được thêm vào."
        case .delete(let playlist) where playlist.isSavedRadio: "Radio biến mất khỏi mục Radio trên mọi thiết bị. Các bài hát vẫn còn."
        case .delete(let playlist):
            playlist.isKeptByServer ? "Playlist bị xoá hẳn trên server, không hoàn tác được. Các bài hát vẫn còn."
                : "Playlist biến mất khỏi app và không quay lại khi server quét. Bản gốc ở nguồn nhạc vẫn còn; lấy lại trong menu lọc của trang Playlist, mục Đã xoá."
        case .clearQueue: "Nhạc đang phát sẽ dừng."
        case .update(let release):
            // chỉ lấy phần thay đổi, bỏ hướng dẫn cài lần đầu ở dưới
            ("\n" + (release.notes.components(separatedBy: "\n## ").first ?? "")).replacing("\n- ", with: "\n• ")
                .trimmingCharacters(in: .whitespacesAndNewlines) + "\n\nApp sẽ tự mở lại. Nhạc đang phát trên máy này bị ngắt vài giây."
        default: nil
        }
    }

    private var action: String {
        switch dialog {
        case .create: "Tạo"
        case .rename: "Đổi tên"
        case .saveQueue: "Lưu"
        case .delete: "Xoá"
        case .clearQueue: "Xoá hàng đợi"
        case .update: "Cập nhật"
        case .tag, .erase, .folders: ""
        }
    }
}

// MARK: Nội dung menu

extension Store {
    func addMenu(_ items: [MediaItem]) -> [MenuEntry] {
        let mine = myPlaylists.filter { $0.uri != items.first?.uri }
        return [.action("Playlist mới…", "plus") { self.dialog = .create(adding: items) }]
            + (mine.isEmpty ? [] : [.divider])
            + mine.map { playlist in .action(playlist.name, "music.note.list") { self.add(items, to: playlist) } }
    }

    /// `playlist` là playlist đang mở, nếu dòng này nằm trong một playlist sửa được.
    func menu(for item: MediaItem, in playlist: MediaItem? = nil, count: Int = 0) -> [MenuEntry] {
        var list: [MenuEntry] = [
            .action("Phát ngay", "play") { self.play([item]) },
            .action("Phát kế tiếp", "text.line.first.and.arrowtriangle.forward") { self.play([item], option: .next) },
            .action("Thêm vào hàng đợi", "text.badge.plus") { self.play([item], option: .add) },
        ]
        if !item.isDynamic {
            let noun = [MediaKind.album: "album", .artist: "nghệ sĩ", .playlist: "playlist"][item.kind ?? .track] ?? "bài"
            list += [.divider, .action("Radio theo \(noun) này", "dot.radiowaves.left.and.right") { self.startRadio(item) }]
            list.append(.action("Lưu radio theo \(noun) này", "plus.circle") { self.saveRadio(item) })
            if item.kind == .track { list.append(.action("Xem bài cùng style", "sparkles") { self.go(.similar(item)) }) }
        }
        list += [.divider, .action(isLiked(item) ? "Bỏ thích" : "Thích", isLiked(item) ? "heart.slash" : "heart") { self.toggleLike(item) }]
        if [.track, .album, .playlist].contains(item.kind) { list.append(.submenu("Thêm vào playlist", "music.note.list", addMenu([item]))) }
        if [.track, .album, .playlist].contains(item.kind), !item.isDynamic {
            list.append(.action(item.kind == .track ? "Gắn thể loại…" : "Gắn thể loại cho mọi bài…", "tag") { self.dialog = .tag([item]) })
        }
        if item.kind == .track { list.append(.action("Mở trên YouTube", "play.rectangle") { self.openOnYouTube(item) }) }
        if item.provider != "library" { list.append(.action("Lưu vào thư viện", "square.and.arrow.down") { self.saveToLibrary(item) }) }
        if item.kind == .track || item.kind == .album {
            let artists = (item.artists ?? []).filter { $0.uri != nil }
            let album = item.kind == .track ? item.album.flatMap { $0.uri == nil ? nil : $0 } : nil
            if !artists.isEmpty || album != nil { list.append(.divider) }
            list += artists.prefix(4).map { artist in .action(artist.name, "music.microphone") { self.open(artist) } }
            if let album { list.append(.action("Đi tới album", "square.stack") { self.open(album) }) }
        }
        if let playlist, let position = item.position {
            list.append(.divider)
            if position > 1 {
                list.append(.action("Chuyển lên đầu", "arrow.up.to.line") { self.move(item, to: 1, in: playlist) })
                list.append(.action("Chuyển lên", "arrow.up") { self.move(item, to: position - 1, in: playlist) })
            }
            if position < count { list.append(.action("Chuyển xuống", "arrow.down") { self.move(item, to: position + 1, in: playlist) }) }
            list.append(.action("Bỏ khỏi playlist này", "minus.circle", destructive: true) { self.remove([item], from: playlist) })
        }
        if isErased(item) {
            list += [.divider, .action("Khôi phục", "arrow.uturn.backward") { self.restore(item) }]
        } else if item.kind == .playlist, item.provider == "library", item.origin != .system {
            list.append(.divider)
            if item.isMyPlaylist { list.append(.action("Đổi tên…", "pencil") { self.dialog = .rename(item) }) }
            list.append(.action(item.isSavedRadio ? "Xoá radio…" : "Xoá playlist…", "trash", destructive: true) { self.dialog = .delete(item) })
        } else if canErase, item.kind == .track, item.provider == "library" || playlist != nil {
            if playlist == nil { list.append(.divider) }
            list.append(.action("Xoá bài hát…", "trash", destructive: true) { self.dialog = .erase(item) })
        }
        return list
    }

    func playerMenu() -> [MenuEntry] {
        func entry(_ player: Player) -> MenuEntry {
            .action(label(player), isLocal(player) ? "laptopcomputer" : "hifispeaker", checked: player.id == playerId, disabled: !player.available) { self.select(player) }
        }
        var list: [MenuEntry] = [localPlayer.map(entry) ?? .action("Máy này (đang kết nối…)", "laptopcomputer", disabled: true) {}, .divider]
        list += players.filter { ($0.available || $0.id == playerId) && !isLocal($0) }.map(entry)
        let others = players.filter { $0.available && $0.id != playerId }
        if current != nil, !others.isEmpty {
            list += [.divider, .submenu("Chuyển nhạc sang", "arrow.right.arrow.left", others.map { player in .action(label(player), isLocal(player) ? "laptopcomputer" : "hifispeaker") { self.transfer(to: player) } })]
        }
        let away = players.filter { !$0.available && $0.id != playerId && !isLocal($0) }
        if !away.isEmpty { list += [.divider, .submenu("Không kết nối (\(away.count))", "wifi.slash", away.map(entry))] }
        return list
    }

    func queueMenu() -> [MenuEntry] {
        let song = current?.media.flatMap { $0.kind == .track ? $0 : nil }
        var list: [MenuEntry] = [
            .action("Tự phát tiếp bài cùng style", "infinity", checked: queue?.autoplay == true, disabled: queue == nil || queue?.isRadio == true) {
                self.setAutoplay(self.queue?.autoplay != true)
            },
        ]
        if let song {
            list += [
                .action("Radio theo bài đang phát", "dot.radiowaves.left.and.right") { self.startRadio(song) },
                .action("Lưu radio theo bài đang phát", "plus.circle") { self.saveRadio(song) },
                .action("Gắn thể loại cho bài đang phát…", "tag") { self.dialog = .tag([song]) },
                .action("Mở bài đang phát trên YouTube", "play.rectangle") { self.openOnYouTube(song) },
            ]
        }
        return list + [
            .divider,
            .action("Lưu thành playlist…", "square.and.arrow.down", disabled: current == nil) { self.dialog = .saveQueue },
            .action("Xoá hàng đợi…", "trash", destructive: true, disabled: current == nil) { self.dialog = .clearQueue },
        ]
    }

    func menu(for item: QueueItem) -> [MenuEntry] {
        var list: [MenuEntry] = [
            .action("Đưa lên phát kế tiếp", "text.line.first.and.arrowtriangle.forward") { self.playNext(item) },
            .action("Bỏ khỏi hàng đợi", "minus.circle") { self.removeQueueItem(item) },
        ]
        guard let media = item.media, media.kind != nil else { return list }
        list.append(.divider)
        if media.kind == .track { list.append(.action("Radio theo bài này", "dot.radiowaves.left.and.right") { self.startRadio(media) }) }
        list.append(.submenu("Thêm vào playlist", "music.note.list", addMenu([media])))
        if media.kind == .track { list.append(.action("Gắn thể loại…", "tag") { self.dialog = .tag([media]) }) }
        if media.kind == .track { list.append(.action("Mở trên YouTube", "play.rectangle") { self.openOnYouTube(media) }) }
        list.append(.action(isLiked(media) ? "Bỏ thích" : "Thích", isLiked(media) ? "heart.slash" : "heart") { self.toggleLike(media) })
        if canErase, media.kind == .track, media.provider == "library", !isErased(media) {
            list += [.divider, .action("Xoá bài hát…", "trash", destructive: true) { self.dialog = .erase(media) }]
        }
        return list
    }
}
