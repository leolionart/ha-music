import Foundation
import Testing
@testable import NhipCore

private func decode<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
}

@Test func addressAcceptsWhatPeoplePaste() {
    #expect(ServerAddress("https://music.example.org/#/playlists/library/3")?.base.absoluteString == "https://music.example.org")
    #expect(ServerAddress("music.example.org")?.webSocket.absoluteString == "wss://music.example.org/ws")
    #expect(ServerAddress("192.168.1.5:8095")?.webSocket.absoluteString == "ws://192.168.1.5:8095/ws")
    #expect(ServerAddress("https://example.org/music/")?.webSocket.absoluteString == "wss://example.org/music/ws")
    #expect(ServerAddress("  ") == nil)
    #expect(ServerAddress("ftp://example.org") == nil)
}

@Test func imageSizesAreOnesTheServerAllows() {
    #expect(ServerAddress.imageSize(forPixels: 68) == 80)
    #expect(ServerAddress.imageSize(forPixels: 300) == 512)
    #expect(ServerAddress.imageSize(forPixels: 9999) == 1024)
}

@Test func trackFallsBackToAlbumArtwork() throws {
    let item: MediaItem = try decode(#"""
    {"item_id":"7","provider":"library","name":"Bài","media_type":"track","uri":"library://track/7","favorite":true,
     "duration":90,"version":"Live","artists":[{"item_id":"1","provider":"library","name":"A"},{"hỏng":1},{"item_id":"2","provider":"library","name":"B"}],
     "metadata":{"images":[]},"album":{"item_id":"3","provider":"library","name":"Al","image":{"path":"x","proxy_id":"abc"}}}
    """#)
    #expect(item.artwork?.proxyId == "abc")
    #expect(item.artistLine == "A, B")
    #expect(item.title == "Bài (Live)")
}

@Test func listsSkipBrokenItemsAndJoinParts() async throws {
    let good = #"{"item_id":"1","provider":"library","name":"A","media_type":"track","uri":"library://track/1"}"#
    let items: [MediaItem] = try await Client.decodeList([
        Data(#"{"message_id":"1","partial":true,"result":[\#(good),{"name":"hỏng"}]}"#.utf8),
        Data(#"{"message_id":"1","result":[\#(good)]}"#.utf8),
    ])
    #expect(items.count == 2)
}

@Test func progressRunsOnlyWhilePlaying() {
    let start = Date(timeIntervalSince1970: 1000)
    let later = start.addingTimeInterval(10)
    #expect(Progress(elapsed: 5, at: start, running: true).position(at: later, duration: 100) == 15)
    #expect(Progress(elapsed: 5, at: start, running: false).position(at: later, duration: 100) == 5)
    #expect(Progress(elapsed: 95, at: start, running: true).position(at: later, duration: 100) == 100)
}

@Test func progressIgnoresClockSkew() throws {
    let json = #"{"queue_id":"q","state":"playing","elapsed_time":5,"elapsed_time_last_updated":1000,"current_item":{"queue_item_id":"i","name":"n","duration":90}}"#
    let queue: PlayQueue = try decode(json)
    #expect(Progress(queue: queue, now: Date(timeIntervalSince1970: 1010)).elapsed == 15)
    #expect(Progress(queue: queue, now: Date(timeIntervalSince1970: 900)).elapsed == 5)
    #expect(Progress(queue: queue, now: Date(timeIntervalSince1970: 9000)).elapsed == 5)
}

@Test func groupedPlayerUsesGroupVolume() throws {
    let player: Player = try decode(#"{"player_id":"p","display_name":"Loa","available":true,"volume_level":20,"group_volume":45,"group_members":["p","q"]}"#)
    #expect(player.volume == 45)
}

@Test func callbackOnlyAcceptsItsOwnPath() {
    func token(_ line: String) -> String? { CallbackListener.token(in: "\(line) HTTP/1.1\r\nHost: x\r\n\r\n", path: "/callback/abc") }
    #expect(token("GET /callback/abc?code=a%2Bb%3D") == "a+b=")
    #expect(token("GET /callback/khac?code=x") == nil)
    #expect(token("GET /callback/abc") == nil)
    #expect(token("POST /callback/abc?code=x") == nil)
}

@Test @MainActor func browserReturnDeliversToken() async throws {
    let listener = CallbackListener()
    defer { listener.stop() }
    let url = try await listener.start()
    #expect(url.host() == "127.0.0.1")
    let (_, wrong) = try await URLSession.shared.data(from: URL(string: "/favicon.ico", relativeTo: url)!)
    #expect((wrong as? HTTPURLResponse)?.statusCode == 404)
    async let token = listener.token()
    let (page, _) = try await URLSession.shared.data(from: url.appending(queryItems: [.init(name: "code", value: "bí mật")]))
    #expect(String(decoding: page, as: UTF8.self).contains("Đã đăng nhập"))
    #expect(try await token == "bí mật")
}

@Test @MainActor func signInCanBeCancelled() async throws {
    let listener = CallbackListener()
    defer { listener.stop() }
    _ = try await listener.start()
    let waiting = Task { try await listener.token() }
    try await Task.sleep(for: .milliseconds(50))
    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
}

/// Chỉ xin địa chỉ trang đăng nhập rồi huỷ, không đăng nhập. Cần NHIP_TEST_HASS=địa chỉ Music Assistant có Home Assistant.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NHIP_TEST_HASS"] != nil))
@MainActor func homeAssistantGivesSignInPage() async throws {
    let address = try #require(ServerAddress(ProcessInfo.processInfo.environment["NHIP_TEST_HASS"]!))
    #expect(try await SignIn.supportsHomeAssistant(address))
    var page: URL?
    let work = Task { try await SignIn.withHomeAssistant(address) { page = $0 } }
    for _ in 0..<100 where page == nil { try await Task.sleep(for: .milliseconds(50)) }
    work.cancel()
    _ = await work.result
    let items = URLComponents(url: try #require(page), resolvingAgainstBaseURL: false)?.queryItems
    print("redirect:", items?.first { $0.name == "redirect_uri" }?.value ?? "-")
    #expect(page?.path() == "/auth/authorize")
}

@Test func discoveryReadsAdvertisedAddress() {
    let music = Discovery.server(.musicAssistant, service: "e3c", txt: ["base_url": "http://192.168.1.9:8095"])
    #expect(music?.url.absoluteString == "http://192.168.1.9:8095")
    let home = Discovery.server(.homeAssistant, service: "Home", txt: ["location_name": "Nhà", "internal_url": "", "base_url": "http://192.168.1.9:8123"])
    #expect(home?.name == "Nhà" && home?.url.port == 8123)
    #expect(Discovery.server(.musicAssistant, service: "x", txt: [:]) == nil)
}

@Test func playlistOriginComesFromServerData() throws {
    func playlist(_ domain: String, _ id: String, editable: Bool) throws -> MediaItem {
        let json = """
        {"item_id":"4","provider":"library","name":"Good Night","uri":"library://playlist/4","media_type":"playlist","is_editable":\(editable),
         "provider_mappings":[{"item_id":"\(id)","provider_domain":"\(domain)","provider_instance":"\(domain)"}]}
        """
        return try JSONDecoder().decode(MediaItem.self, from: Data(json.utf8))
    }
    #expect(try playlist("builtin", "random_tracks", editable: false).origin == .system)
    #expect(try playlist("builtin", "Nhạc của tôi", editable: true).origin == .mine)
    #expect(try playlist("ytmusic", "PL1", editable: true).origin == .mine)
    #expect(try playlist("ytmusic", "PL2", editable: false).origin == .saved)
}

@Test func qualityOnlyMarksLossless() throws {
    func format(_ type: String, _ codec: String, _ rate: Int, _ bits: Int) -> String {
        #"{"content_type":"\#(type)","codec_type":"\#(codec)","sample_rate":\#(rate),"bit_depth":\#(bits)}"#
    }
    func quality(_ json: String) throws -> AudioFormat.Quality? { try JSONDecoder().decode(AudioFormat.self, from: Data(json.utf8)).quality }
    #expect(try quality(format("flac", "?", 44100, 16)) == .lossless)
    #expect(try quality(format("flac", "flac", 48000, 24)) == .hiRes)
    #expect(try quality(format("flac", "flac", 96000, 16)) == .hiRes)
    #expect(try quality(format("m4a", "alac", 44100, 16)) == .lossless)
    #expect(try quality(format("m4a", "aac", 48000, 24)) == nil)
    #expect(try quality(format("mp3", "mp3", 44100, 16)) == nil)
    #expect(try quality(format("?", "?", 44100, 16)) == nil)

    func mapping(_ id: String, _ available: Bool, _ format: String) -> String {
        #"{"item_id":"\#(id)","provider_domain":"x","provider_instance":"x","available":\#(available),"audio_format":\#(format)}"#
    }
    let maps = [mapping("1", true, format("mp3", "mp3", 44100, 16)), mapping("2", true, format("flac", "flac", 44100, 16)),
                mapping("3", false, format("flac", "flac", 96000, 24))].joined(separator: ",")
    let track = #"{"item_id":"1","provider":"library","name":"a","uri":"library://track/1","media_type":"track","provider_mappings":[\#(maps)]}"#
    // bản Hi-Res không còn nghe được nên không tính
    #expect(try JSONDecoder().decode(MediaItem.self, from: Data(track.utf8)).bestFormat?.quality == .lossless)
    // đang phát từ nguồn nén thì không gắn huy hiệu
    let playing = #"{"queue_item_id":"q","name":"a","media_item":\#(track),"streamdetails":{"audio_format":\#(format("mp3", "mp3", 44100, 16))}}"#
    #expect(try JSONDecoder().decode(QueueItem.self, from: Data(playing.utf8)).format?.quality == nil)
}

@Test func pcmKeepsSignAndChannels() throws {
    // hai mẫu 24-bit: trái = -1, +0,5; phải = 0, -0,5
    let data = Data([0, 0, 0x80, 0, 0, 0, 0, 0, 0x40, 0, 0, 0xC0])
    let buffer = try #require(StreamFormat(rate: 48000, channels: 2, bits: 24).buffer(data))
    let lanes = try #require(buffer.floatChannelData)
    #expect(buffer.frameLength == 2)
    #expect([lanes[0][0], lanes[0][1], lanes[1][0], lanes[1][1]] == [-1, 0.5, 0, -0.5])
}

@Test func clockTrustsFastestReply() {
    var clock = ClockSync()
    #expect(!clock.isReady)
    clock.add(sent: 0, serverReceived: 1_000_900, serverSent: 1_000_900, received: 1000)
    clock.add(sent: 2000, serverReceived: 1_002_050, serverSent: 1_002_050, received: 2100)
    #expect(clock.offset == 1_000_000)
}

@Test func playerNameDropsRepeatedSuffix() {
    #expect(Player.cleanName("💻" + String(repeating: " (AirPlay)", count: 30)) == "💻 (AirPlay)")
    #expect(Player.cleanName("Phòng khách") == "Phòng khách")
    #expect(Player.cleanName(String(repeating: "a", count: 90)).count == 40)
}
