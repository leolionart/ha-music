import AppKit
import HAMusicCore
import Observation
import SwiftUI

enum Route: Hashable {
    case favorites(MediaKind)
    case library(MediaKind)
    case collection(MediaItem)
    case similar(MediaItem)
    case radio
    case mix(Mix)
    case search
}

@MainActor @Observable
final class Store {
    enum Phase: Equatable { case signedOut, connecting, ready, offline }

    var phase = Phase.signedOut
    var message: String?
    var theme = Theme()

    private(set) var address: ServerAddress?
    private(set) var players: [Player] = []
    private(set) var queues: [String: PlayQueue] = [:]
    private(set) var queueItems: [QueueItem] = []
    private(set) var progress = Progress(elapsed: 0, at: .now, running: false)
    private(set) var playlists: [MediaItem] = []
    /// Các thể loại đang có bài.
    private(set) var genres: [MediaItem] = []
    /// Tăng mỗi lần gắn thể loại, để trang đang mở tải lại.
    var tagEdits = 0
    /// Tăng mỗi lần server quét xong thư viện.
    private(set) var libraryScans = 0
    private(set) var scanning = false
    /// Các bài mới thêm nhất trước khi quét, chỉ có khi người dùng tự bấm quét. Không so tổng số bài, vì cùng lúc có thể có bài bị xoá.
    @ObservationIgnored private var newestBefore: Set<String>?
    @ObservationIgnored private var scanTimeout: Task<Void, Never>?
    /// Lần nghe mới hơn dữ liệu đã tải, theo uri.
    private var played: [String: Date] = [:]
    /// Trạng thái thích mới hơn dữ liệu đã tải, theo uri.
    private(set) var likes: [String: Bool] = [:]
    /// Lần thả tim gần nhất từ app này, để trái tim của đúng bài đó nảy lên.
    private(set) var lastLike: (item: MediaItem, count: Int)?
    /// Trạng thái đã xoá mới hơn dữ liệu đã tải, theo uri.
    private var erased: [String: Bool] = [:]

    /// Thư mục đã nối của từng nguồn nhạc, theo mã nguồn.
    var folders = Saved.folders
    let shelf = MixShelf()

    var route = Route.favorites(.track)
    private(set) var history: [Route] = []
    /// 1 khi mở trang mới, -1 khi quay lại, 0 khi đổi thẻ; trang mới trượt vào theo hướng này.
    private(set) var direction: CGFloat = 0
    /// Đang chờ kết quả tìm kiếm.
    var searching = false
    var query = ""
    var showQueue = false { didSet { if showQueue { reloadQueue() } else { queueItems = [] } } }
    /// Chỉ vẽ viền focus khi đang dùng phím Tab; macOS tự focus nút đầu tiên lúc mở cửa sổ.
    var keyboardFocus = false
    @ObservationIgnored var openMini: () -> Void = {}
    var focusSearch = 0
    var showNowPlaying = false
    var dialog: Dialog?
    /// Bản mới hơn bản đang chạy.
    var update: Release?
    var updateStep: UpdateStep?
    /// Tăng sau mỗi lần app sửa nội dung một playlist, để trang đang mở tải lại.
    private(set) var playlistEdits: [String: Int] = [:]
    var palette: Palette?

    @ObservationIgnored private(set) var client: Client?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var playlistLoad: Task<Void, Never>?
    @ObservationIgnored private var queueLoad: Task<Void, Never>?
    @ObservationIgnored private var volumeSend: Task<Void, Never>?
    @ObservationIgnored private var messageClear: Task<Void, Never>?

    #if DEBUG
    @ObservationIgnored fileprivate var sampleItems: [QueueItem] = []
    #endif

    private(set) var playerId: String?

    /// Máy này, hiện ra trên server như một loa.
    @ObservationIgnored private(set) lazy var local = LocalPlayer(
        id: Saved.localId, name: "\(Host.current().localizedName ?? "Mac") (HA Music)", volume: Saved.localVolume, silent: Self.isTesting
    ) { Saved.localVolume = $0 }
    @ObservationIgnored private var localRunning = false
    @ObservationIgnored private var idlePlay: Task<Void, Never>?
    var localPlayer: Player? { players.first(where: isLocal) }
    func isLocal(_ player: Player) -> Bool { player.clientId == Saved.localId }
    func label(_ player: Player) -> String { isLocal(player) ? "Máy này" : player.name }

    private static var isTesting: Bool {
        #if DEBUG
        Preview.isRequested
        #else
        false
        #endif
    }

    /// Chế độ thử chỉ làm loa khi cần, để không bỏ lại một loa chết trên server.
    private static var usesLocal: Bool {
        #if DEBUG
        !Preview.isRequested || Preview.usesLocal
        #else
        true
        #endif
    }

    func lastPlayed(_ item: MediaItem) -> Date? {
        (played.isEmpty ? nil : item.aliases.lazy.compactMap { self.played[$0] }.first) ?? item.playedAt
    }

    // MARK: Quét thư viện

    /// Người dùng bấm quét: hỏi mọi nguồn nhạc, rồi báo có thêm bao nhiêu bài.
    func scan() {
        guard !scanning else { return }
        setScanning(true)
        show("Đang tìm bài mới…", seconds: 600)
        Task {
            do {
                guard let client else { throw URLError(.notConnectedToInternet) }
                newestBefore = Set(try await client.library(.track, filter: LibraryFilter(sort: .added)).map(\.uri))
                _ = try await client.scan(localOnly: false)
                Saved.scannedAt = .now
            } catch {
                setScanning(false)
                show((error as? URLError)?.code == .notConnectedToInternet ? "Chưa kết nối được server." : error.localizedDescription)
            }
        }
    }

    /// Tự quét khi mở hoặc quay lại app, cách nhau ít nhất một giờ và chỉ nguồn file, để không bắt server làm nhiều.
    func scanIfStale() {
        guard phase == .ready, !scanning, !Self.isTesting, Saved.scannedAt.distance(to: .now) > 3600 else { return }
        Saved.scannedAt = .now
        // tài khoản không có quyền quét thì server vẫn quét theo lịch riêng
        Task { _ = try? await client?.scan(localOnly: true) }
    }

    private func setScanning(_ on: Bool) {
        scanning = on
        scanTimeout?.cancel()
        guard on else { newestBefore = nil; return }
        scanTimeout = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { setScanning(false); show("Server vẫn đang quét, bài mới sẽ tự hiện khi xong.") }
        }
    }

    private func scanFinished() {
        libraryScans += 1
        reloadPlaylists()
        reloadGenres()
        guard scanning else { return }
        let before = newestBefore
        setScanning(false)
        Task {
            guard let before, let now = try? await client?.library(.track, filter: LibraryFilter(sort: .added)) else { return show("Đã quét xong.") }
            let new = now.prefix { !before.contains($0.uri) }.count
            show(new > 0 ? "Có thêm \(new) bài mới." : "Đã quét xong, không có bài mới.")
        }
    }

    // MARK: Trạng thái đang phát

    var player: Player? { players.first { $0.id == playerId } }
    var queue: PlayQueue? {
        guard let player else { return nil }
        return player.activeSource.flatMap { queues[$0] } ?? queues[player.id]
    }
    var current: QueueItem? { queue?.current }
    var isPlaying: Bool { queue?.isPlaying ?? false }

    func isLiked(_ item: MediaItem) -> Bool { likeOverride(item) ?? item.favorite ?? false }
    func likeOverride(_ item: MediaItem) -> Bool? { likes.isEmpty ? nil : item.aliases.lazy.compactMap { self.likes[$0] }.first }
    private func setLike(_ item: MediaItem, _ on: Bool) { for alias in item.aliases { likes[alias] = on; if on { erased[alias] = false } } }

    var canErase: Bool { client?.canErase ?? false }
    /// Mục đã xoá trong app nhưng còn ở nguồn nhạc; server lưu nó là "không thích".
    func isErased(_ item: MediaItem) -> Bool {
        guard canErase else { return false }
        return (erased.isEmpty ? nil : item.aliases.lazy.compactMap { self.erased[$0] }.first) ?? (item.favorite == false)
    }
    func setErased(_ item: MediaItem, _ on: Bool) { for alias in item.aliases { erased[alias] = on; likes[alias] = false } }

    // MARK: Kết nối

    func start() {
        reloadTheme()
        guard let server = Saved.server, let address = ServerAddress(server),
              let token = Credentials.token(for: address.base.absoluteString) else { return }
        self.address = address
        self.token = token
        Task { await connect() }
    }

    /// Đăng nhập lần đầu; chỉ lưu khi server đã chấp nhận.
    func signIn(address: ServerAddress, token: String?, username: String, password: String, remember: Bool = true) async throws {
        let client = Client(address: address)
        do {
            try await client.open()
            let token = if let token { token } else { try await client.login(username: username, password: password) }
            try await client.authenticate(token: token)
            if remember {
                try Credentials.save(token, for: address.base.absoluteString)
                Saved.server = address.base.absoluteString
            }
            self.address = address
            self.token = token
            try await attach(client)
        } catch {
            client.close()
            throw error
        }
    }

    /// Sau khi thay app: để bản mới tự lưu token, macOS khỏi hỏi lại mật khẩu Keychain.
    func handOverToken(to bundle: URL) async {
        guard let address, !token.isEmpty, !Self.isTesting, let name = Bundle.main.executableURL?.lastPathComponent else { return }
        _ = await Credentials.handOver(token, for: address.base.absoluteString, to: bundle.appending(path: "Contents/MacOS/\(name)"))
    }

    func signOut() {
        retry?.cancel()
        localRunning = false
        Task { await local.stop() }
        client?.onClose = nil
        client?.close()
        client = nil
        if let address { Credentials.remove(for: address.base.absoluteString) }
        players = []; queues = [:]; queueItems = []; playlists = []; genres = []; likes = [:]; erased = [:]; history = []
        palette = nil; showNowPlaying = false; showQueue = false; dialog = nil
        shelf.clear()
        ArtworkLoader.shared.clear()
        phase = .signedOut
    }

    private func connect() async {
        guard let address else { return }
        if phase != .offline { phase = .connecting }
        let client = Client(address: address)
        do {
            try await client.open()
            try await client.authenticate(token: token)
            try await attach(client)
        } catch let error as ServerError where error.isAuth {
            client.close()
            show("Token không còn dùng được, cần đăng nhập lại.")
            phase = .signedOut
        } catch {
            client.close()
            scheduleRetry()
        }
    }

    private var delay = 1.0

    private func scheduleRetry() {
        phase = .offline
        retry?.cancel()
        let wait = delay
        delay = min(delay * 2, 30)
        retry = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { await connect() }
        }
    }

    func reconnectNow() {
        guard phase == .offline else { return }
        delay = 1
        retry?.cancel()
        retry = Task { await connect() }
    }

    private func attach(_ client: Client) async throws {
        self.client?.onClose = nil
        self.client?.close()
        self.client = client
        client.onEvent = { [weak self] in self?.receive($0) }
        async let players = client.list("players/all", of: Player.self)
        async let queues = client.list("player_queues/all", of: PlayQueue.self)
        async let playlists = client.library(.playlist)
        self.players = Self.sorted(try await players)
        self.queues = Dictionary(try await queues.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        likes = [:]; erased = [:]; played = [:]
        self.playlists = try await playlists.filter { !isErased($0) }
        client.onClose = { [weak self] _ in
            guard let self, self.client === client else { return }
            self.setScanning(false)
            self.client = nil
            self.scheduleRetry()
        }
        reloadGenres()
        delay = 1
        choosePlayer()
        syncProgress()
        phase = .ready
        if showQueue { reloadQueue() }
        if !localRunning, Self.usesLocal, let address {
            localRunning = true
            let token = token
            Task { await local.start(address: address, token: token) }
        }
        scanIfStale()
    }

    private static func sorted(_ list: [Player]) -> [Player] {
        list.filter { !$0.isHidden }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func choosePlayer() {
        if player?.available == true { return }
        let saved = players.first { $0.available && wasPicked($0) }
        let playing = players.first { $0.available && $0.state == "playing" }
        if let pick = saved ?? playing ?? players.first(where: \.available) { playerId = pick.id }
    }

    /// Loa người dùng tự chọn lần trước. App tự chọn thay thì không lưu, để còn quay về được.
    private func wasPicked(_ player: Player) -> Bool { Saved.player == (isLocal(player) ? Self.thisMac : player.id) }
    private static let thisMac = "this-mac"

    func select(_ player: Player) {
        playerId = player.id
        Saved.player = isLocal(player) ? Self.thisMac : player.id
        syncProgress()
        if showQueue { reloadQueue() }
    }

    // MARK: Sự kiện từ server

    private func receive(_ event: ServerEvent) {
        switch event.name {
        case "player_added", "player_updated":
            guard let player = event.decode(Player.self) else { return }
            var list = players.filter { $0.id != player.id }
            list.append(player)
            players = Self.sorted(list)
            if isLocal(player), player.available, !Saved.localOffered {
                Saved.localOffered = true
                // lần đầu có loa này: mặc định phát tại đây, trừ khi nhạc đang phát ở loa khác
                if !isPlaying { select(player) }
            }
            // máy này nối vào sau app vài giây: quay về nếu lần trước đã chọn nó
            if isLocal(player), player.available, playerId != player.id, wasPicked(player) { select(player) }
            if playerId == nil { choosePlayer() }
            if player.id == playerId { syncProgress() }
        case "player_removed":
            players.removeAll { $0.id == event.objectId }
            choosePlayer()
        case "queue_added", "queue_updated":
            guard let new = event.decode(PlayQueue.self) else { return }
            queues[new.id] = new
            if new.id == queue?.id { syncProgress() }
        case "queue_time_updated":
            guard event.objectId == queue?.id, let elapsed = event.decode(Double.self) else { return }
            progress = Progress(elapsed: elapsed, at: .now, running: isPlaying)
        case "queue_items_updated":
            if showQueue, event.objectId == queue?.id { reloadQueue() }
        case "music_sync_completed":
            scanFinished()
        case "media_item_played":
            if let uri = event.objectId { played[uri] = .now }
        case "favorite_updated":
            guard let update = event.decode(FavoriteUpdate.self),
                  likes[update.uri] != (update.favorite == true) || erased[update.uri] != (update.favorite == false) else { return }
            likes[update.uri] = update.favorite == true
            erased[update.uri] = update.favorite == false
            if update.uri.contains("://playlist/") { reloadPlaylists() }
            // thay đổi đến từ app khác: tra các mã còn lại để playlist cũng đổi theo
            Task {
                guard let item = try? await client?.item(uri: update.uri) else { return }
                if update.favorite == false { setErased(item, true) } else { setErased(item, false); setLike(item, update.favorite == true) }
            }
        case "media_item_added", "media_item_updated", "media_item_deleted":
            if event.objectId?.contains("://playlist/") == true { reloadPlaylists() }
        default: break
        }
    }

    private func syncProgress() {
        guard let queue else { return progress = Progress(elapsed: 0, at: .now, running: false) }
        progress = Progress(queue: queue)
    }

    func reloadQueue() {
        queueLoad?.cancel()
        guard let client, let id = queue?.id else { queueItems = []; return }
        // hàng đợi có thể rất dài, chỉ tải phần quanh bài đang phát
        let offset = max(0, (queue?.currentIndex ?? 0) - 20)
        queueLoad = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled,
                  let items = try? await client.list("player_queues/items", ["queue_id": id, "limit": 200, "offset": offset], of: QueueItem.self),
                  !Task.isCancelled else { return }
            // mở hàng đợi hay đổi loa thì hiện ngay; chỉ thêm, bớt, sang bài mới chạy hiệu ứng
            let known = Set(queueItems.map(\.id))
            withAnimation(items.contains { known.contains($0.id) } ? Motion.list : nil) { queueItems = items }
        }
    }

    func reloadGenres() {
        Task { if let list = try? await client?.genres() { genres = list } }
    }

    func reloadPlaylists() {
        // đồng bộ thư viện bắn ra rất nhiều sự kiện liên tiếp
        playlistLoad?.cancel()
        playlistLoad = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let all = try? await client?.library(.playlist), !Task.isCancelled else { return }
            let list = all.filter { !isErased($0) }
            playlists = list
            // trang đang mở giữ bản cũ của playlist, thay bằng bản có tên và ảnh mới
            func fresh(_ route: Route) -> Route {
                guard case .collection(let old) = route, let new = list.first(where: { $0.uri == old.uri }) else { return route }
                return .collection(new)
            }
            if fresh(route) != route { route = fresh(route) }
            history = history.map(fresh)
        }
    }

    func playlistChanged(_ playlist: MediaItem) {
        playlistEdits[playlist.uri, default: 0] += 1
        reloadPlaylists()
    }

    /// Playlist đã xoá thì không để người dùng quay lại trang của nó.
    func forget(_ playlist: MediaItem) {
        func gone(_ route: Route) -> Bool { if case .collection(let item) = route { item.uri == playlist.uri } else { false } }
        history.removeAll(where: gone)
        if gone(route) { route = history.popLast() ?? .favorites(.track) }
    }

    // MARK: Điều hướng

    func go(_ next: Route) {
        showNowPlaying = false
        guard next != route else { return }
        direction = 1
        history.append(route)
        if history.count > 50 { history.removeFirst() }
        route = next
    }

    func back() {
        guard let last = history.popLast() else { return }
        direction = -1
        route = last
    }

    /// Đổi thẻ trong Yêu thích: không trượt, không thêm vào lịch sử.
    func switchTab(_ next: Route) {
        direction = 0
        route = next
    }

    // MARK: Thao tác

    func show(_ text: String, seconds: Double = 4) {
        message = text
        messageClear?.cancel()
        messageClear = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { message = nil }
        }
    }

    func perform(_ work: @escaping @MainActor (Client) async throws -> Void) {
        guard let client else { return show("Chưa kết nối được server.") }
        Task {
            do { try await work(client) } catch { show(error.localizedDescription) }
        }
    }

    private func playerCommand(_ name: String, _ args: [String: Any] = [:]) {
        guard let playerId else { return show("Chưa chọn loa.") }
        perform { try await $0.run("players/cmd/\(name)", args.merging(["player_id": playerId]) { a, _ in a }) }
    }

    func playPause() { playerCommand("play_pause") }

    /// Loa đã chọn có thể nối vào sau app vài giây; trong lúc chờ app tạm chọn loa khác, phát ra đó dễ làm ồn chỗ không ai ngờ.
    private var onPickedPlayer: Bool {
        guard phase == .ready, let player, player.available else { return false }
        return Saved.player == nil || wasPicked(player)
    }

    /// Phím Play bấm lúc app chưa sẵn sàng hoặc chưa có bài nào: chờ nối xong, phát tiếp bài dở, không có thì phát các bài vừa nghe.
    func playFromIdle() {
        guard idlePlay == nil else { return }
        idlePlay = Task {
            defer { idlePlay = nil }
            for _ in 0..<60 where !onPickedPlayer { try? await Task.sleep(for: .milliseconds(250)) }
            // hàng đợi cũ của loa về sau chính nó một chút
            if current == nil { try? await Task.sleep(for: .seconds(1)) }
            if phase == .signedOut { return }
            guard onPickedPlayer, let client else { return show("Chưa nối được loa đã chọn nên chưa phát.") }
            if isPlaying { return }
            if current != nil { return playPause() }
            do {
                var songs = try await client.library(.track, filter: LibraryFilter(sort: .recent, playedOnly: true)).filter { !isErased($0) }
                if songs.isEmpty { songs = try await client.library(.track).filter { !isErased($0) }.shuffled() }
                if songs.isEmpty { show("Thư viện chưa có bài nào để phát.") }
                play(Array(songs.prefix(Mix.length)))
            } catch { show(error.localizedDescription) }
        }
    }

    func next() { playerCommand("next") }
    func previous() { playerCommand("previous") }

    func seek(to seconds: Double) {
        progress = Progress(elapsed: seconds, at: .now, running: isPlaying)
        playerCommand("seek", ["position": Int(seconds)])
    }

    func setVolume(_ value: Double) {
        guard let index = players.firstIndex(where: { $0.id == playerId }) else { return }
        let value = min(max(value.rounded(), 0), 100)
        players[index].volume = value
        let grouped = players[index].groupMembers.count > 1
        // kéo thanh trượt tạo rất nhiều giá trị, chỉ gửi giá trị sau cùng
        volumeSend?.cancel()
        volumeSend = Task {
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled { playerCommand(grouped ? "group_volume" : "volume_set", ["volume_level": Int(value)]) }
        }
    }

    func toggleShuffle() {
        guard let queue else { return }
        perform { try await $0.run("player_queues/shuffle", ["queue_id": queue.id, "shuffle_enabled": !queue.shuffle]) }
    }

    func cycleRepeat() {
        guard let queue else { return }
        let next = ["off": "all", "all": "one"][queue.repeatMode] ?? "off"
        perform { try await $0.run("player_queues/repeat", ["queue_id": queue.id, "repeat_mode": next]) }
    }

    func playQueueItem(_ item: QueueItem) {
        guard let queue else { return }
        perform { try await $0.run("player_queues/play_index", ["queue_id": queue.id, "index": item.id]) }
    }

    func removeQueueItem(_ item: QueueItem) {
        guard let queue else { return }
        perform { try await $0.run("player_queues/delete_item", ["queue_id": queue.id, "item_id_or_index": item.id]) }
    }

    func play(_ items: [MediaItem], option: Client.PlayOption = .replace) {
        guard let id = queue?.id ?? playerId else { return show("Chưa chọn loa.") }
        guard !items.isEmpty else { return }
        perform { [weak self] in
            try await $0.play(items.map(\.uri), on: id, option: option)
            if option == .next { self?.show("Sẽ phát kế tiếp.") }
            if option == .add { self?.show("Đã thêm vào hàng đợi.") }
        }
    }

    /// Phát một bài trong danh sách rồi phát tiếp các bài sau nó.
    func play(_ track: MediaItem, at index: Int, of list: [MediaItem], in container: MediaItem?) {
        guard let id = queue?.id ?? playerId else { return show("Chưa chọn loa.") }
        if let container, container.kind == .playlist || container.kind == .album {
            perform { try await $0.play([container.uri], on: id, option: .replace, startItem: track.uri) }
        } else {
            let uris = list[index...].prefix(200).map(\.uri)
            // đang bật trộn bài thì server xáo cả danh sách; startItem giữ bài vừa bấm phát trước
            perform { try await $0.play(uris, on: id, option: .replace, startItem: track.uri) }
        }
    }

    func toggleLike(_ item: MediaItem) {
        let old = isLiked(item)
        // dòng vừa bỏ thích trong trang Yêu thích thu lại thay vì biến mất
        withAnimation(Motion.list) { setLike(item, !old) }
        if !old { lastLike = (item, (lastLike?.count ?? 0) + 1) }
        perform { [weak self] client in
            do { try await client.setFavorite(item, !old) } catch {
                self?.setLike(item, old)
                throw error
            }
        }
    }

    func toggleLikeCurrent() {
        if let media = current?.media { toggleLike(media) }
    }

    // MARK: Giao diện

    func reloadTheme() {
        do { theme = try Theme.load() } catch { show("theme.json bị lỗi, đang giữ giao diện cũ.") }
    }

    func accent(_ scheme: ColorScheme) -> Color {
        theme.fixedAccent ?? palette?.accent(scheme) ?? (scheme == .dark ? Color(red: 0.45, green: 0.75, blue: 1) : Color(red: 0.05, green: 0.47, blue: 0.92))
    }

    func editTheme() {
        do {
            try Theme.createFileIfNeeded()
            NSWorkspace.shared.open(Theme.file)
        } catch { show(error.localizedDescription) }
    }
}

#if DEBUG
extension Store {
    /// Dữ liệu mẫu để chụp giao diện không cần server.
    func loadSample(_ queue: PlayQueue, _ player: Player, _ items: [QueueItem]) {
        players = [player]; queues = [queue.id: queue]; playerId = player.id
        progress = Progress(queue: queue)
        phase = .ready
        sampleItems = items
    }
    func showSampleQueue(_ on: Bool) { showQueue = on; queueItems = on ? sampleItems : [] }
}
#endif
