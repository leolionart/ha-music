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

    public func library(_ kind: MediaKind, favorite: Bool? = nil, search: String = "", offset: Int = 0) async throws -> [MediaItem] {
        var args: [String: Any] = ["limit": Self.pageSize, "offset": offset]
        if let favorite { args["favorite"] = favorite }
        if !search.isEmpty { args["search"] = search }
        return try await list("music/\(kind.path)/library_items", args, of: MediaItem.self)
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

    public func similar(to track: MediaItem, limit: Int = 50) async throws -> [MediaItem] {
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
