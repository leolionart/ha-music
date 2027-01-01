import Foundation

public enum MediaKind: String, CaseIterable, Sendable {
    case track, album, artist, playlist, radio

    /// Tên nhóm lệnh trên server, ví dụ `music/tracks/library_items`.
    public var path: String { rawValue + "s" }
}

/// Bỏ qua phần tử hỏng thay vì làm hỏng cả danh sách khi server đổi cấu trúc.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public struct ItemImage: Decodable, Hashable, Sendable {
    public let path: String
    public let proxyId: String?
    public let remotelyAccessible: Bool?

    enum CodingKeys: String, CodingKey {
        case path, proxyId = "proxy_id", remotelyAccessible = "remotely_accessible"
    }
}

/// Bản rút gọn dùng cho nghệ sĩ và album đi kèm một bài hát.
public struct ItemRef: Decodable, Hashable, Sendable {
    public let itemId: String
    public let provider: String
    public let name: String
    public let uri: String?
    public let image: ItemImage?
    public let metadata: ItemMetadata?

    enum CodingKeys: String, CodingKey { case itemId = "item_id", provider, name, uri, image, metadata }
}

public struct ItemMetadata: Decodable, Hashable, Sendable {
    public let images: [ItemImage]?
}

public struct MediaItem: Decodable, Hashable, Sendable {
    public let itemId: String
    public let provider: String
    public let name: String
    public let mediaType: String
    public let uri: String
    public let version: String?
    public let favorite: Bool?
    public let duration: Double?
    public let year: Int?
    public let owner: String?
    public let isEditable: Bool?
    /// Vị trí trong playlist, tính từ 1. Server cần số này để chuyển hoặc bỏ bài.
    public let position: Int?
    /// Danh sách tự đổi sau mỗi lần phát, ví dụ radio theo bài.
    public let isDynamic: Bool
    public let artists: [ItemRef]?
    public let album: ItemRef?
    public let artwork: ItemImage?
    /// Mọi mã của cùng một mục. Playlist trả mã của nguồn nhạc, hàng đợi trả mã thư viện,
    /// nên phải so theo danh sách này chứ không so `uri`.
    public let aliases: [String]
    /// Bản chất lượng cao nhất đang nghe được, chỉ có khi là nhạc không nén mất dữ liệu.
    public let bestFormat: AudioFormat?
    /// Ngày vào thư viện và lần nghe gần nhất. Server chỉ trả đủ trong bản đầy đủ của mục thư viện.
    public let addedAt: Date?
    public let playedAt: Date?
    /// Các file của bài trên server; rỗng nếu bài chỉ có ở dịch vụ trực tuyến.
    public let files: [FileRef]
    /// Mọi nguồn của bài đều là file.
    public let isOnlyFiles: Bool
    /// Video YouTube gốc. Bài tải bằng yt-dlp có link trong thẻ comment, server trả ở `metadata.description` của bản đầy đủ.
    public let videoId: String?

    enum CodingKeys: String, CodingKey {
        case addedAt = "date_added", playedAt = "last_played"
        case itemId = "item_id", provider, name, mediaType = "media_type", uri, version, favorite, duration
        case year, owner, isEditable = "is_editable", position, isDynamic = "is_dynamic", artists, album, image, metadata
        case mappings = "provider_mappings"
    }

    private struct Details: Decodable { let description: String? }

    private struct Mapping: Decodable {
        let item_id: String
        let provider_domain: String
        let provider_instance: String
        let available: Bool?
        let audio_format: AudioFormat?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(String.self, forKey: .itemId)
        provider = try c.decode(String.self, forKey: .provider)
        name = try c.decode(String.self, forKey: .name)
        mediaType = try c.decode(String.self, forKey: .mediaType)
        uri = (try? c.decode(String.self, forKey: .uri)) ?? "\(provider)://\(mediaType)/\(itemId)"
        version = try? c.decode(String.self, forKey: .version)
        favorite = try? c.decode(Bool.self, forKey: .favorite)
        duration = try? c.decode(Double.self, forKey: .duration)
        year = try? c.decode(Int.self, forKey: .year)
        owner = try? c.decode(String.self, forKey: .owner)
        isEditable = try? c.decode(Bool.self, forKey: .isEditable)
        position = try? c.decode(Int.self, forKey: .position)
        isDynamic = (try? c.decode(Bool.self, forKey: .isDynamic)) ?? false
        artists = (try? c.decode([Lossy<ItemRef>].self, forKey: .artists))?.compactMap(\.value)
        album = try? c.decode(ItemRef.self, forKey: .album)
        artwork = (try? c.decode(ItemImage.self, forKey: .image))
            ?? (try? c.decode(ItemMetadata.self, forKey: .metadata))?.images?.first
            ?? album?.image ?? album?.metadata?.images?.first
        addedAt = (try? c.decode(String.self, forKey: .addedAt)).flatMap { try? Date($0, strategy: .iso8601) }
        playedAt = (try? c.decode(Double.self, forKey: .playedAt)).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        var aliases = [uri]
        let mappings = (try? c.decode([Lossy<Mapping>].self, forKey: .mappings))?.compactMap(\.value) ?? []
        bestFormat = mediaType == "track" ? mappings.filter { $0.available != false }.compactMap(\.audio_format).filter { $0.quality != nil }
            .max { ($0.quality!, $0.bitDepth, $0.sampleRate) < ($1.quality!, $1.bitDepth, $1.sampleRate) } : nil
        let local = mediaType == "track" ? mappings.filter { $0.provider_domain.hasPrefix("filesystem_local") } : []
        files = local.map { FileRef(source: $0.provider_instance, path: $0.item_id) }
        isOnlyFiles = !local.isEmpty && local.count == mappings.count
        videoId = mediaType != "track" ? nil
            : mappings.first { $0.provider_domain == "ytmusic" && YouTube.isId($0.item_id) }?.item_id
            ?? (provider.hasPrefix("ytmusic") && YouTube.isId(itemId) ? itemId : nil)
            ?? (try? c.decode(Details.self, forKey: .metadata))?.description.flatMap(YouTube.id(link:))
        for m in mappings {
            for source in [m.provider_instance, m.provider_domain] {
                let alias = "\(source)://\(mediaType)/\(m.item_id)"
                if !aliases.contains(alias) { aliases.append(alias) }
            }
        }
        self.aliases = aliases
    }

    public func isSame(as other: MediaItem) -> Bool {
        uri == other.uri || aliases.contains { other.aliases.contains($0) }
    }

    public enum PlaylistOrigin: Sendable {
        /// Music Assistant tự tạo và tự cập nhật, không sửa hay xoá được.
        case system
        /// Người dùng sửa được.
        case mine
        /// Lưu từ dịch vụ nhạc, người khác tạo.
        case saved
    }

    /// Dựa vào nguồn và quyền sửa do server trả về, không đoán theo tên.
    public var origin: PlaylistOrigin? {
        guard kind == .playlist else { return nil }
        if isEditable == true { return .mine }
        return aliases.contains { $0.hasPrefix("builtin://playlist/") } ? .system : .saved
    }

    public var kind: MediaKind? { MediaKind(rawValue: mediaType) }
    /// Radio đã lưu: server coi nó là playlist tự đổi bài.
    public var isSavedRadio: Bool { kind == .playlist && aliases.contains { $0.hasPrefix("radio_playlist") } }
    /// Playlist do chính Music Assistant giữ, nên xoá là mất hẳn. Playlist từ file hay dịch vụ nhạc thì lần quét sau lại thêm vào.
    public var isKeptByServer: Bool { isSavedRadio || (kind == .playlist && aliases.contains { $0.hasPrefix("builtin://playlist/") }) }
    public var title: String {
        if isSavedRadio { return name.replacing(" Endless Mix", with: "") }
        guard let version, !version.isEmpty else { return name }
        return "\(name) (\(version))"
    }
    public var artistLine: String { (artists ?? []).map(\.name).joined(separator: ", ") }
    public var subtitle: String {
        switch kind {
        case .playlist where isSavedRadio: "Radio tự đổi bài"
        case .playlist:
            switch origin {
            case .system: "Mặc định, tự cập nhật"
            case .mine: "Của tôi"
            default: owner.flatMap { $0.isEmpty ? nil : $0 } ?? "Đã lưu"
            }
        case .album: [artistLine, year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        default: artistLine
        }
    }
}

public struct SearchResults: Decodable, Sendable {
    public let tracks, albums, artists, playlists, radio: [MediaItem]

    enum CodingKeys: String, CodingKey { case tracks, albums, artists, playlists, radio }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func list(_ key: CodingKeys) -> [MediaItem] {
            (try? c.decode([Lossy<MediaItem>].self, forKey: key))?.compactMap(\.value) ?? []
        }
        tracks = list(.tracks); albums = list(.albums); artists = list(.artists)
        playlists = list(.playlists); radio = list(.radio)
    }

    public var isEmpty: Bool {
        tracks.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty && radio.isEmpty
    }
}

public struct Player: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let available: Bool
    public let state: String?
    public var volume: Double?
    public let groupMembers: [String]
    public let activeSource: String?
    public let isHidden: Bool
    /// Mã mà app làm loa tự khai khi kết nối.
    public let clientId: String?

    enum CodingKeys: String, CodingKey {
        case id = "player_id", name = "display_name", available, enabled, state
        case volume = "volume_level", groupVolume = "group_volume", groupMembers = "group_members"
        case activeSource = "active_source", hidden, hideInUI = "hide_in_ui", device = "device_info"
    }
    private struct Device: Decodable { let identifiers: [String: String]? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = Self.cleanName((try? c.decode(String.self, forKey: .name)) ?? id)
        available = (try? c.decode(Bool.self, forKey: .available)) ?? false
        state = try? c.decode(String.self, forKey: .state)
        groupMembers = (try? c.decode([String].self, forKey: .groupMembers)) ?? []
        activeSource = try? c.decode(String.self, forKey: .activeSource)
        let own = try? c.decode(Double.self, forKey: .volume)
        volume = groupMembers.count > 1 ? (try? c.decode(Double.self, forKey: .groupVolume)) ?? own : own
        clientId = (try? c.decode(Device.self, forKey: .device))?.identifiers?["uuid"]
        isHidden = (try? c.decode(Bool.self, forKey: .hidden)) == true
            || (try? c.decode(Bool.self, forKey: .hideInUI)) == true
            || (try? c.decode(Bool.self, forKey: .enabled)) == false
    }

    /// Music Assistant có lỗi nối thêm " (AirPlay)" vào tên sau mỗi lần loa kết nối lại, khi tên gốc chỉ có một ký tự (ví dụ 💻).
    static func cleanName(_ name: String) -> String {
        let suffix = " (AirPlay)"
        var base = name
        while base.hasSuffix(suffix) { base.removeLast(suffix.count) }
        let clean = base.isEmpty || base == name ? name : base + suffix
        return clean.count > 40 ? clean.prefix(39) + "…" : clean
    }
}

public struct QueueItem: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let duration: Double?
    public let media: MediaItem?
    public let image: ItemImage?
    /// Định dạng nguồn mà server đang thật sự phát; chưa phát thì nil.
    public let streamFormat: AudioFormat?

    enum CodingKeys: String, CodingKey {
        case id = "queue_item_id", name, duration, media = "media_item", image, stream = "streamdetails"
    }

    private struct Stream: Decodable { let audio_format: AudioFormat? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        duration = try? c.decode(Double.self, forKey: .duration)
        media = try? c.decode(MediaItem.self, forKey: .media)
        image = try? c.decode(ItemImage.self, forKey: .image)
        streamFormat = (try? c.decode(Stream.self, forKey: .stream))?.audio_format
    }

    /// Ưu tiên bản đang phát: bài có FLAC vẫn có thể đang phát từ nguồn nén.
    public var format: AudioFormat? { streamFormat ?? media?.bestFormat }

    public var title: String { media?.title ?? name }
    public var artwork: ItemImage? { image ?? media?.artwork }
}

public struct PlayQueue: Decodable, Identifiable, Sendable {
    public let id: String
    public let state: String?
    public let shuffle: Bool
    public let repeatMode: String
    /// Hết hàng đợi thì server tự thêm bài tương tự.
    public let autoplay: Bool
    /// Đang phát radio theo bài: server tự nối bài, không trộn hay lặp được.
    public let isRadio: Bool
    public let currentIndex: Int?
    public let current: QueueItem?
    public let elapsed: Double
    public let elapsedUpdatedAt: Double?

    enum CodingKeys: String, CodingKey {
        case id = "queue_id", state, shuffle = "shuffle_enabled", repeatMode = "repeat_mode"
        case autoplay = "autoplay_enabled", isRadio = "is_dynamic"
        case currentIndex = "current_index", current = "current_item"
        case elapsed = "elapsed_time", elapsedUpdatedAt = "elapsed_time_last_updated"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = try? c.decode(String.self, forKey: .state)
        shuffle = (try? c.decode(Bool.self, forKey: .shuffle)) ?? false
        repeatMode = (try? c.decode(String.self, forKey: .repeatMode)) ?? "off"
        autoplay = (try? c.decode(Bool.self, forKey: .autoplay)) ?? false
        isRadio = (try? c.decode(Bool.self, forKey: .isRadio)) ?? false
        currentIndex = try? c.decode(Int.self, forKey: .currentIndex)
        current = try? c.decode(QueueItem.self, forKey: .current)
        elapsed = (try? c.decode(Double.self, forKey: .elapsed)) ?? 0
        elapsedUpdatedAt = try? c.decode(Double.self, forKey: .elapsedUpdatedAt)
    }

    public var isPlaying: Bool { state == "playing" }
}

/// Vị trí phát tại một thời điểm; giao diện tự nội suy nên không phải hỏi server mỗi giây.
public struct Progress: Equatable, Sendable {
    public var elapsed: Double
    public var at: Date
    public var running: Bool

    public init(elapsed: Double, at: Date, running: Bool) {
        self.elapsed = elapsed; self.at = at; self.running = running
    }

    public init(queue: PlayQueue, now: Date = Date()) {
        var elapsed = queue.elapsed
        if queue.isPlaying, let updated = queue.elapsedUpdatedAt {
            // đồng hồ hai máy có thể lệch nhau, nên bỏ qua khoảng cách vô lý
            let gap = now.timeIntervalSince1970 - updated
            if gap > 0, gap < (queue.current?.duration ?? 3600) { elapsed += gap }
        }
        self.init(elapsed: elapsed, at: now, running: queue.isPlaying)
    }

    public func position(at now: Date, duration: Double) -> Double {
        let value = running ? elapsed + now.timeIntervalSince(at) : elapsed
        return min(max(value, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
    }
}

public func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// Cách sắp xếp và lọc một trang thư viện.
public struct LibraryFilter: Codable, Equatable, Sendable {
    public enum Sort: String, Codable, CaseIterable, Sendable {
        case name = "sort_name", artist = "artist_name", added = "timestamp_added_desc", recent = "last_played_desc", most = "play_count_desc"
    }

    public var sort: Sort
    /// Mã thể loại trong thư viện.
    public var genre: String?
    public var playedOnly: Bool

    public init(sort: Sort = .name, genre: String? = nil, playedOnly: Bool = false) {
        self.sort = sort
        self.genre = genre
        self.playedOnly = playedOnly
    }
}
