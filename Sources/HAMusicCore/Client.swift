import Foundation

public struct ServerError: LocalizedError, Sendable {
    public let code: Int
    public let message: String
    public var errorDescription: String? { message }
    /// 20 = cần đăng nhập, 21 = đăng nhập thất bại, 23 = token sai hoặc hết hạn.
    public var isAuth: Bool { [20, 21, 23].contains(code) }
}

public struct ServerEvent: Sendable {
    public let name: String
    public let objectId: String?
    let raw: Data

    private struct Payload<T: Decodable>: Decodable { let data: T }
    public func decode<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(Payload<T>.self, from: raw).data
    }
}

public struct FavoriteUpdate: Decodable, Sendable {
    public let uri: String
    public let favorite: Bool?
}

/// Một kết nối WebSocket tới Music Assistant. Mất kết nối thì tạo client mới.
@MainActor
public final class Client {
    public let address: ServerAddress
    public private(set) var schema = 0
    public var onEvent: ((ServerEvent) -> Void)?
    public var onClose: ((Error?) -> Void)?

    private let session = URLSession(configuration: .ephemeral)
    private var socket: URLSessionWebSocketTask?
    private var nextId = 0
    private var waiting: [String: CheckedContinuation<[Data], Error>] = [:]
    private var partials: [String: [Data]] = [:]
    private var closed = false

    public init(address: ServerAddress) { self.address = address }

    private struct Envelope: Decodable, Sendable {
        let message_id: String?
        let event: String?
        let object_id: String?
        let error_code: Int?
        let details: String?
        let partial: Bool?
        let schema_version: Int?
    }

    // MARK: Kết nối

    public func open() async throws {
        let socket = session.webSocketTask(with: address.webSocket)
        socket.maximumMessageSize = 64 << 20
        self.socket = socket
        socket.resume()
        // server gửi thông tin phiên bản ngay khi mở kết nối
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        let hello = try Self.data(await socket.receive())
        schema = (try? JSONDecoder().decode(Envelope.self, from: hello))?.schema_version ?? 0
        Task { await listen(socket) }
    }

    public func close() { finish(nil) }

    private func listen(_ socket: URLSessionWebSocketTask) async {
        do {
            while true {
                let data = try Self.data(await socket.receive())
                if let envelope = await Self.parse(data) { handle(envelope, data) }
            }
        } catch { finish(error) }
    }

    /// Đọc JSON ngoài main thread để danh sách lớn không làm khựng giao diện.
    private nonisolated static func parse(_ data: Data) async -> Envelope? {
        try? JSONDecoder().decode(Envelope.self, from: data)
    }

    private nonisolated static func data(_ message: URLSessionWebSocketTask.Message) throws -> Data {
        switch message {
        case .data(let data): data
        case .string(let text): Data(text.utf8)
        @unknown default: throw URLError(.cannotParseResponse)
        }
    }

    private func handle(_ envelope: Envelope, _ data: Data) {
        if let name = envelope.event {
            onEvent?(ServerEvent(name: name, objectId: envelope.object_id, raw: data))
        } else if let id = envelope.message_id {
            if let code = envelope.error_code {
                partials[id] = nil
                waiting.removeValue(forKey: id)?
                    .resume(throwing: ServerError(code: code, message: envelope.details ?? "Lỗi \(code)"))
            } else if envelope.partial == true {
                partials[id, default: []].append(data)
            } else {
                let chunks = (partials.removeValue(forKey: id) ?? []) + [data]
                waiting.removeValue(forKey: id)?.resume(returning: chunks)
            }
        }
    }

    private func finish(_ error: Error?) {
        guard !closed else { return }
        closed = true
        socket?.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
        let pending = waiting
        waiting = [:]
        partials = [:]
        pending.values.forEach { $0.resume(throwing: error ?? URLError(.cancelled)) }
        onClose?(error)
    }

    // MARK: Lệnh

    private func send(_ command: String, _ args: [String: Any]) async throws -> [Data] {
        guard let socket, !closed else { throw URLError(.notConnectedToInternet) }
        nextId += 1
        let id = String(nextId)
        let body = try JSONSerialization.data(withJSONObject: ["message_id": id, "command": command, "args": args])
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            socket.send(.string(String(decoding: body, as: UTF8.self))) { error in
                guard let error else { return }
                Task { @MainActor in self.waiting.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
    }

    private struct Answer<T: Decodable>: Decodable { let result: T }

    public func run(_ command: String, _ args: [String: Any] = [:]) async throws {
        _ = try await send(command, args)
    }

    public func get<T: Decodable & Sendable>(_ command: String, _ args: [String: Any] = [:], as type: T.Type) async throws -> T {
        let chunks = try await send(command, args)
        return try await Self.decode(chunks[chunks.count - 1])
    }

    public func list<T: Decodable & Sendable>(_ command: String, _ args: [String: Any] = [:], of type: T.Type) async throws -> [T] {
        try await Self.decodeList(await send(command, args))
    }

    private nonisolated static func decode<T: Decodable & Sendable>(_ data: Data) async throws -> T {
        try JSONDecoder().decode(Answer<T>.self, from: data).result
    }

    nonisolated static func decodeList<T: Decodable & Sendable>(_ chunks: [Data]) async throws -> [T] {
        try chunks.flatMap { try JSONDecoder().decode(Answer<[Lossy<T>]>.self, from: $0).result.compactMap(\.value) }
    }

    // MARK: Đăng nhập

    public func authenticate(token: String) async throws {
        try await run("auth", ["token": token, "device_name": "HA Music (macOS)"])
    }

    private struct Login: Decodable, Sendable { let access_token: String?; let error: String? }

    /// Đổi tài khoản lấy token; mật khẩu không được giữ lại.
    public func login(username: String, password: String) async throws -> String {
        let answer = try await get("auth/login", ["username": username, "password": password, "device_name": "HA Music (macOS)"], as: Login.self)
        guard let token = answer.access_token else {
            throw ServerError(code: 21, message: answer.error ?? "Sai tài khoản hoặc mật khẩu")
        }
        return token
    }

    // MARK: Thư viện

    public static let pageSize = 500

    public func library(_ kind: MediaKind, favorite: Bool? = nil, filter: LibraryFilter = LibraryFilter(), offset: Int = 0) async throws -> [MediaItem] {
        var args: [String: Any] = ["limit": Self.pageSize, "offset": offset, "order_by": filter.sort.rawValue]
        // bản rút gọn không có ngày thêm và lần nghe gần nhất
        if kind == .track { args["summary"] = false }
        if let favorite { args["favorite"] = favorite }
        if filter.playedOnly { args["played_only"] = true }
        if let genre = filter.genre.flatMap({ Int($0) }) { args["genre"] = [genre] }
        return try await list("music/\(kind.path)/library_items", args, of: MediaItem.self)
    }

    private struct Source: Decodable, Sendable { let instance_id: String; let name: String?; let domain: String?; let available: Bool?; let type: String?; let is_streaming_provider: Bool? }

    /// Bảo server tìm bài mới; xong thì server bắn `music_sync_completed`. Tự server chỉ quét file 12 giờ một lần.
    /// `localOnly` bỏ qua dịch vụ trực tuyến, và chỉ xin một loại vì nguồn file luôn quét hết trong một lượt.
    /// Trả về false nếu không có nguồn nào để quét.
    public func scan(localOnly: Bool) async throws -> Bool {
        guard localOnly else { try await run("music/sync"); return true }
        let sources = try await list("providers", of: Source.self).filter { $0.type == "music" && $0.is_streaming_provider == false && $0.instance_id != "builtin" }
        guard !sources.isEmpty else { return false }
        try await run("music/sync", ["media_types": ["track"], "providers": sources.map(\.instance_id)])
        return true
    }

    /// Các nguồn nhạc dạng thư mục trên server.
    public func fileSources() async throws -> [FileSource] {
        try await list("providers", of: Source.self).filter { $0.type == "music" && $0.domain?.hasPrefix("filesystem_local") == true }
            .map { FileSource(id: $0.instance_id, name: $0.name ?? $0.instance_id) }
    }

    /// Đường dẫn vài bài của một nguồn, để nhận ra thư mục của nguồn đó trên máy này.
    public func samplePaths(of source: FileSource) async throws -> [String] {
        var found: [String] = [], offset = 0
        while found.count < 24 {
            let page = try await library(.track, offset: offset)
            found += page.flatMap(\.files).filter { $0.source == source.id }.map(\.path)
            offset += page.count
            if page.count < Self.pageSize { break }
        }
        return Array(found.prefix(24))
    }

    public func tracks(in item: MediaItem, offset: Int = 0) async throws -> [MediaItem] {
        let command: String
        switch item.kind {
        case .playlist: command = "music/playlists/playlist_tracks"
        case .album: command = "music/albums/album_tracks"
        case .artist: command = "music/artists/artist_tracks"
        default: return []
        }
        return try await list(command, [
            "item_id": item.itemId, "provider_instance_id_or_domain": item.provider,
            "limit": Self.pageSize, "offset": offset,
        ], of: MediaItem.self)
    }

    public func search(_ query: String) async throws -> SearchResults {
        try await get("music/search", [
            "search_query": query, "media_types": MediaKind.allCases.map(\.rawValue), "limit": 25,
        ], as: SearchResults.self)
    }

    /// Chỉ tìm bài hát trên một dịch vụ; trả về nil nếu server chưa nối dịch vụ đó.
    /// Tìm chung thì server chỉ lấy vài bài đầu của YouTube Music, và bỏ qua hẳn khi thư viện đã có bài trùng tên.
    public func searchTracks(_ query: String, on domain: String = "ytmusic") async throws -> [MediaItem]? {
        guard try await list("providers", of: Source.self).contains(where: { $0.domain == domain && $0.available != false }) else { return nil }
        return try await get("music/search", [
            "search_query": query, "media_types": ["track"], "limit": 25, "providers": [domain],
        ], as: SearchResults.self).tracks
    }

    /// Trang kết quả của YouTube, để mở bằng trình duyệt.
    public nonisolated static func youTubePage(_ query: String) -> URL {
        var page = URLComponents(string: "https://www.youtube.com/results")!
        page.queryItems = [URLQueryItem(name: "search_query", value: query)]
        // URLComponents giữ nguyên dấu cộng, còn YouTube đọc nó là dấu cách
        page.percentEncodedQuery = page.percentEncodedQuery?.replacing("+", with: "%2B")
        return page.url!
    }

    public func item(uri: String) async throws -> MediaItem {
        try await get("music/item_by_uri", ["uri": uri], as: MediaItem.self)
    }

    public func setFavorite(_ item: MediaItem, _ on: Bool) async throws {
        if on {
            try await run("music/favorites/add_item", ["item": item.uri])
            return
        }
        // bỏ thích cần mã trong thư viện, nên item của nguồn nhạc ngoài phải tra lại trước
        let target = item.provider == "library" ? item : try await self.item(uri: item.uri)
        try await run("music/favorites/remove_item", ["media_type": target.mediaType, "library_item_id": target.itemId])
    }

    // MARK: Playlist

    /// Server tự bung album và playlist thành từng bài, và bỏ qua bài đã có.
    public func add(_ uris: [String], toPlaylist playlist: MediaItem) async throws {
        try await runTask("music/playlists/add_playlist_tracks", ["db_playlist_id": playlist.itemId, "uris": uris])
    }

    public func createPlaylist(_ name: String) async throws -> MediaItem {
        try await get("music/playlists/create_playlist", ["name": name], as: MediaItem.self)
    }

    /// Gửi kèm uri để server từ chối nếu playlist vừa bị đổi ở nơi khác, tránh bỏ nhầm bài.
    public func remove(_ tracks: [MediaItem], fromPlaylist playlist: MediaItem) async throws {
        let placed = tracks.filter { $0.position != nil }
        guard !placed.isEmpty else { return }
        try await runTask("music/playlists/remove_playlist_tracks", [
            "db_playlist_id": playlist.itemId, "positions_to_remove": placed.map { $0.position! }, "uris": placed.map(\.uri),
        ])
    }

    public func move(_ track: MediaItem, to position: Int, inPlaylist playlist: MediaItem) async throws {
        guard let from = track.position else { return }
        try await run("music/playlists/move_playlist_track", [
            "db_playlist_id": playlist.itemId, "from_position": from, "to_position": position, "uri": track.uri,
        ])
    }

    /// Server chỉ nhận nguyên bản ghi, nên lấy về, đổi tên rồi gửi lại để không mất trường nào.
    public func rename(_ playlist: MediaItem, to name: String) async throws {
        let answer = try await send("music/playlists/get", ["item_id": playlist.itemId, "provider_instance_id_or_domain": playlist.provider])
        guard let json = try JSONSerialization.jsonObject(with: answer[answer.count - 1]) as? [String: Any],
              var record = json["result"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        record["name"] = name
        record["sort_name"] = NSNull()
        try await run("music/playlists/update", ["item_id": playlist.itemId, "update": record, "overwrite": true])
    }

    public func removeFromLibrary(_ item: MediaItem) async throws {
        try await run("music/library/remove_item", ["media_type": item.mediaType, "library_item_id": item.itemId])
    }

    /// Server cũ trả `favorite = false` cho mọi mục chưa thích, nên chỉ tin dấu "không thích" từ bản đã thử.
    public var canErase: Bool { schema >= 133 }

    /// Xoá sao cho quét lại thư viện không đưa về. `music/library/remove_item` chỉ xoá bản ghi của server, còn file hay
    /// bài trên dịch vụ nhạc vẫn đó, nên những mục ấy được đánh dấu "không thích": dấu này còn nguyên sau khi quét,
    /// và server cũng không chọn bài đó cho radio.
    public func erase(_ item: MediaItem) async throws {
        if item.isKeptByServer { return try await removeFromLibrary(item) }
        try await run("music/favorites/set_item", ["item": item.uri, "favorite": false])
    }

    public func restore(_ item: MediaItem) async throws {
        try await run("music/favorites/set_item", ["item": item.uri, "favorite": NSNull()])
    }

    /// Bỏ mọi lần xuất hiện của một bài trong playlist; trả về false nếu playlist không có bài đó.
    public func drop(_ track: MediaItem, fromPlaylist playlist: MediaItem) async throws -> Bool {
        var found: [MediaItem] = [], offset = 0
        while true {
            let page = try await tracks(in: playlist, offset: offset)
            found += page.filter(track.isSame)
            offset += page.count
            if page.count < Self.pageSize { break }
        }
        try await remove(found, fromPlaylist: playlist)
        return !found.isEmpty
    }

    private struct ServerTask: Decodable, Sendable { let id: String?; let status: String?; let last_error: String? }

    /// Sửa playlist chạy nền trên server: chờ xong mới báo, để lỗi không bị nuốt mất.
    private func runTask(_ command: String, _ args: [String: Any]) async throws {
        var task = try await get(command, args, as: ServerTask.self)
        for turn in 0..<360 {
            switch task.status {
            case "failed", "cancelled": throw ServerError(code: 0, message: task.last_error ?? "Server không sửa được playlist.")
            case "pending", "running": break
            default: return
            }
            guard let id = task.id else { return }
            try await Task.sleep(for: .milliseconds(turn < 60 ? 250 : 1000))
            // tài khoản thường không được xem tác vụ; khi đó coi như lệnh đã nhận
            guard let next = try? await get("tasks/get", ["task_id": id], as: ServerTask.self) else { return }
            task = next
        }
        throw ServerError(code: 0, message: "Server đang bận, playlist sẽ đổi khi server làm xong.")
    }

    // MARK: Gợi ý

    /// Bài cùng thể loại trong thư viện, rồi tới gợi ý của nguồn nhạc. Thể loại quá rộng thì xếp cuối.
    public func similar(to track: MediaItem, limit: Int = 50) async throws -> [MediaItem] {
        var scores: [String: Double] = [:], close: [MediaItem] = [], broad: [MediaItem] = []
        let most = 200
        for genre in ((try? await genres(of: track)) ?? []).prefix(6) {
            guard let songs = try? await tracks(inGenre: genre, limit: most) else { continue }
            for song in songs where !song.isSame(as: track) {
                if scores[song.uri] == nil { if songs.count < most { close.append(song) } else { broad.append(song) } }
                // thể loại càng ít bài thì càng nói đúng style
                scores[song.uri, default: 0] += 1 / Double(songs.count)
            }
        }
        close = Array(close.enumerated().sorted { (-scores[$0.element.uri]!, $0.offset) < (-scores[$1.element.uri]!, $1.offset) }.map(\.element).prefix(limit))
        var result = close
        do {
            for song in try await suggestions(for: track, limit: limit) where !result.contains(where: song.isSame) { result.append(song) }
        } catch where !scores.isEmpty {}
        for song in broad.prefix(limit) where !result.contains(where: song.isSame) { result.append(song) }
        return result
    }

    /// Gốc để dựng radio. Nguồn nhạc không có gợi ý thì dùng thể loại hẹp nhất của bài, rồi tới nghệ sĩ có từ hai bài,
    /// cuối cùng mới tới nhãn chung chung (`isBroadGenre`). Không có gì thì trả nil, vì server sẽ chèn bài ngẫu nhiên.
    public func radioSeed(for item: MediaItem) async throws -> MediaItem? {
        guard item.kind == .track else { return item }
        if let found = try? await suggestions(for: item, limit: 1), !found.isEmpty { return item }
        var best: (MediaItem, Int)?, broad: (MediaItem, Int)?
        for genre in try await genres(of: item) {
            let count = try await tracks(inGenre: genre, limit: 200).count
            guard count > 1 else { continue }
            if genre.isBroadGenre { if count < broad?.1 ?? .max { broad = (genre, count) } }
            else if count < best?.1 ?? .max { best = (genre, count) }
        }
        if let best { return best.0 }
        return try await artistWithSongs(of: item) ?? broad?.0
    }

    /// Nghệ sĩ nhiều bài nhất của bài này. Một bài duy nhất thì server chỉ phát lại đúng bài đó.
    private func artistWithSongs(of track: MediaItem) async throws -> MediaItem? {
        // bài trong playlist mang mã của file, còn nghệ sĩ phải lấy theo mã thư viện
        let known = track.provider == "library" ? track : try await item(uri: track.uri)
        var best: (MediaItem, Int)?
        for uri in (known.artists ?? []).prefix(4).compactMap(\.uri) {
            guard let artist = try? await item(uri: uri), let count = try? await tracks(in: artist).count else { continue }
            if count > 1, count > best?.1 ?? 0 { best = (artist, count) }
        }
        return best?.0
    }

    /// Lưu radio vào thư viện của server, nên mọi thiết bị đều thấy.
    public func saveRadio(_ seed: MediaItem) async throws {
        try await run("music/library/add_item", ["item": Self.radioURI(seed)])
    }

    // MARK: Thể loại

    /// Các thể loại đang có bài.
    public func genres() async throws -> [MediaItem] {
        try await list("music/genres/library_items", ["media_type": "track", "limit": Self.pageSize, "order_by": "sort_name"], of: MediaItem.self)
    }

    public func genres(of track: MediaItem) async throws -> [MediaItem] {
        guard let id = try await libraryId(of: track, adding: false) else { return [] }
        return try await list("music/genres/genres_for_media_item", ["media_type": "track", "media_id": id], of: MediaItem.self)
    }

    /// Lấy thể loại theo tên, chưa có thì tạo.
    public func genre(named name: String) async throws -> MediaItem {
        let found = try await list("music/genres/library_items", ["search": name, "hide_empty": false, "limit": Self.pageSize], of: MediaItem.self)
        if let same = found.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) { return same }
        return try await get("music/genres/add", [
            "item": ["item_id": "0", "provider": "library", "name": name, "media_type": "genre", "provider_mappings": [Any]()] as [String: Any],
        ], as: MediaItem.self)
    }

    /// Nhãn gắn tay nằm trong cơ sở dữ liệu của server và còn nguyên sau khi quét lại thư viện.
    public func tag(_ track: MediaItem, add: [MediaItem], remove: [MediaItem] = []) async throws {
        guard let id = try await libraryId(of: track, adding: !add.isEmpty) else { return }
        for genre in add {
            // đã từng gỡ thì phải bỏ dấu loại trừ, không thì lần quét sau hai bên trái nhau
            try? await run("music/genres/remove_genre_exclusion", ["genre_id": genre.itemId, "media_type": "track", "media_id": id])
            try await run("music/genres/add_media_mapping", ["genre_id": genre.itemId, "media_type": "track", "media_id": id])
        }
        for genre in remove {
            // chỉ xoá nhãn thì nhãn của nguồn nhạc sẽ quay lại ở lần quét sau
            try await run("music/genres/exclude_genre_from_media_item", ["genre_id": genre.itemId, "media_type": "track", "media_id": id])
        }
    }

    public func tracks(inGenre genre: MediaItem, limit: Int) async throws -> [MediaItem] {
        guard let id = Int(genre.itemId) else { return [] }
        return try await list("music/tracks/library_items", ["genre": [id], "limit": limit, "order_by": "random"], of: MediaItem.self)
    }

    /// Thể loại gắn theo mã thư viện, còn bài trong playlist lại mang mã của nguồn nhạc.
    private func libraryId(of track: MediaItem, adding: Bool) async throws -> String? {
        if track.provider == "library" { return track.itemId }
        let known = try await item(uri: track.uri)
        if known.provider == "library" { return known.itemId }
        return adding ? try await get("music/library/add_item", ["item": track.uri], as: MediaItem.self).itemId : nil
    }

    private func suggestions(for track: MediaItem, limit: Int) async throws -> [MediaItem] {
        try await list("music/tracks/similar_tracks", [
            "item_id": track.itemId, "provider_instance_id_or_domain": track.provider, "allow_lookup": true, "limit": limit,
        ], of: MediaItem.self)
    }

    /// Danh sách phát vô tận do server dựng từ một bài, album, nghệ sĩ hay playlist.
    public static func radioURI(_ seed: MediaItem) -> String { "radio_playlist://playlist/\(seed.uri)" }

    // MARK: Phát nhạc

    public enum PlayOption: String { case replace, next, add, replaceNext = "replace_next" }

    public func play(_ uris: [String], on queue: String, option: PlayOption, startItem: String? = nil) async throws {
        var args: [String: Any] = ["queue_id": queue, "media": uris, "option": option.rawValue]
        if let startItem { args["start_item"] = startItem }
        try await run("player_queues/play_media", args)
    }
}
