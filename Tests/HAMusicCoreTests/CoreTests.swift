import CryptoKit
import Foundation
import CryptoKit
import Testing
@testable import HAMusicCore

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

/// Chỉ xin địa chỉ trang đăng nhập rồi huỷ, không đăng nhập. Cần HAMUSIC_TEST_HASS=địa chỉ Music Assistant có Home Assistant.
@Test(.enabled(if: ProcessInfo.processInfo.environment["HAMUSIC_TEST_HASS"] != nil))
@MainActor func homeAssistantGivesSignInPage() async throws {
    let address = try #require(ServerAddress(ProcessInfo.processInfo.environment["HAMUSIC_TEST_HASS"]!))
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

// MARK: Cập nhật

/// App giả đủ để ký và cài: id, phiên bản và một file chạy.
private func fakeApp(_ folder: URL, version: String, id: String = "studio.naai.update-test") throws -> URL {
    let app = folder.appending(path: "Thử 'nháy' \(version)/App.app")
    try FileManager.default.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
    let plist = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "run", "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
    let run = app.appending(path: "Contents/MacOS/run")
    try Data("#!/bin/sh\n".utf8).write(to: run)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
    try tool("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    return app
}

private func tool(_ path: String, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}

private func packed(_ app: URL, version: String) throws -> (URL, Release) {
    let zip = app.deletingLastPathComponent().appending(path: "app.zip")
    try tool("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, zip.path)
    let hash = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
    return (zip, Release(version: version, notes: "", zip: zip, sha256: hash))
}

@Test func updateReplacesOnlyWithGenuineBuild() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ha-music-update-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let old = try fakeApp(folder, version: "1.0.0")
    func version() -> String? { Updater.info(old)?.version }
    let own = #"identifier "studio.naai.update-test""#

    let (zip, release) = try packed(fakeApp(folder, version: "1.0.1"), version: "1.0.1")
    let wrongHash = Release(version: "1.0.1", notes: "", zip: zip, sha256: String(repeating: "0", count: 64))
    #expect(throws: UpdateError.self) { try Updater.install(zip: zip, wrongHash, over: old, signature: own) }

    let (otherZip, other) = try packed(fakeApp(folder, version: "1.0.2", id: "khac"), version: "1.0.2")
    #expect(throws: UpdateError.self) { try Updater.install(zip: otherZip, other, over: old, signature: own) }

    let broken = try fakeApp(folder, version: "1.0.3")
    try Data("#!/bin/sh\necho sửa sau khi ký\n".utf8).write(to: broken.appending(path: "Contents/MacOS/run"))
    let (brokenZip, brokenRelease) = try packed(broken, version: "1.0.3")
    #expect(throws: UpdateError.self) { try Updater.install(zip: brokenZip, brokenRelease, over: old, signature: own) }
    #expect(version() == "1.0.0")

    // đúng gói nhưng không ký bằng chứng chỉ của HA Music
    #expect(throws: UpdateError.self) { try Updater.install(zip: zip, release, over: old) }
    #expect(version() == "1.0.0")

    try Updater.install(zip: zip, release, over: old, signature: own)
    #expect(version() == "1.0.1")
}

@Test func releaseNeedsZipWithDigest() throws {
    func json(_ asset: String) -> Data { Data(#"{"tag_name":"v1.10.0","body":"- Mới","assets":[\#(asset)]}"#.utf8) }
    let release = try Updater.parse(json(#"{"name":"a.zip","browser_download_url":"https://example.com/a.zip","digest":"sha256:ab"}"#))
    #expect(release?.version == "1.10.0" && release?.sha256 == "ab")
    #expect(try Updater.parse(json(#"{"name":"a.zip","browser_download_url":"https://example.com/a.zip","digest":null}"#)) == nil)
    #expect(try Updater.parse(json(#"{"name":"a.dmg","browser_download_url":"https://example.com/a.dmg","digest":"sha256:ab"}"#)) == nil)
    #expect(Updater.isNewer("0.10.0", than: "0.9.3") && !Updater.isNewer("0.3.0", than: "0.3.0") && !Updater.isNewer("0.2.9", than: "0.3.0"))
}

/// Tải bản phát hành thật về, thay một app giả bản cũ trong thư mục tạm. Chỉ chạy khi có mạng và được yêu cầu.
@Test(.enabled(if: ProcessInfo.processInfo.environment["HAMUSIC_TEST_UPDATE"] != nil))
func installsPublishedRelease() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ha-music-update-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let old = try fakeApp(folder, version: "0.0.1", id: "studio.naai.nhip")
    let release = try #require(try await Updater.check())
    try await Updater.install(release, over: old)
    #expect(Updater.info(old)?.version == release.version)
}

@Test func youTubePageKeepsTheQuery() {
    #expect(Client.youTubePage("Sơn Tùng & a+b").absoluteString
        == "https://www.youtube.com/results?search_query=S%C6%A1n%20T%C3%B9ng%20%26%20a%2Bb")
}

@Test func youTubeIdOnlyFromAPlainLink() {
    #expect(YouTube.id(link: "https://www.youtube.com/watch?v=abcDEF-_123&t=5") == "abcDEF-_123")
    #expect(YouTube.id(link: " https://youtu.be/abcDEF-_123\n") == "abcDEF-_123")
    #expect(YouTube.id(link: "https://music.youtube.com/watch?v=abcDEF-_123") == "abcDEF-_123")
    #expect(YouTube.id(link: "Nghe thêm: https://www.youtube.com/watch?v=abcDEF-_123") == nil)
    #expect(YouTube.id(link: "https://example.org/watch?v=abcDEF-_123") == nil)
    #expect(YouTube.id(link: "https://www.youtube.com/watch?v=ngan") == nil)
}

@Test func trackKnowsItsFilesAndVideo() throws {
    let item: MediaItem = try decode(#"""
    {"item_id":"7","provider":"library","name":"Bài","media_type":"track","uri":"library://track/7",
     "metadata":{"description":"https://www.youtube.com/watch?v=abcDEF-_123"},
     "provider_mappings":[{"item_id":"a/b.ogg","provider_domain":"filesystem_local","provider_instance":"filesystem_local--x"}]}
    """#)
    #expect(item.files == [FileRef(source: "filesystem_local--x", path: "a/b.ogg")])
    #expect(item.isOnlyFiles)
    #expect(item.videoId == "abcDEF-_123")
    let online: MediaItem = try decode(#"""
    {"item_id":"8","provider":"library","name":"Bài","media_type":"track","uri":"library://track/8",
     "provider_mappings":[{"item_id":"a/b.ogg","provider_domain":"filesystem_local","provider_instance":"filesystem_local--x"},
                          {"item_id":"abcDEF-_456","provider_domain":"ytmusic","provider_instance":"ytmusic--y"}]}
    """#)
    #expect(!online.isOnlyFiles)
    #expect(online.videoId == "abcDEF-_456")
}

/// Xoá một bài chỉ được đụng tới file của bài đó.
@Test func deletingATrackKeepsEverythingElse() throws {
    let files = FileManager.default
    let base = files.temporaryDirectory.appending(path: "ha-music-\(UUID().uuidString)"), root = base.appending(path: "nhac")
    defer { try? files.removeItem(at: base) }
    try files.createDirectory(at: root.appending(path: "a"), withIntermediateDirectories: true)
    func put(_ path: String) throws { try Data("x".utf8).write(to: base.appending(path: path)) }
    for name in ["Bài.ogg", "Bài.jpg", "Bài.nfo", "Bài.txt", "Bài 2.jpg", "Bài.remix.jpg", "cover.jpg", "đôi.flac", "đôi.mp3", "đôi.jpg"] { try put("nhac/a/\(name)") }
    try put("ngoai.ogg")
    try files.createSymbolicLink(at: root.appending(path: "ra-ngoai"), withDestinationURL: base)

    #expect(MusicFolder.locate("../ngoai.ogg", in: root) == nil)
    #expect(MusicFolder.locate("ra-ngoai/ngoai.ogg", in: root) == nil)
    #expect(MusicFolder.locate("/a/Bài.ogg", in: root) == nil)
    #expect(MusicFolder.locate("a", in: root) == nil)
    #expect(MusicFolder.locate("a/Bài.jpg", in: root) == nil)
    #expect(MusicFolder.locate("", in: root) == nil)
    #expect(MusicFolder.root(from: root.appending(path: "a"), holding: ["a/Bài.ogg", "a/mất.ogg"])?.lastPathComponent == "nhac")
    #expect(MusicFolder.root(from: root, holding: ["b/Bài.ogg"]) == nil)
    #expect(MusicFolder.root(from: root, holding: []) == nil)

    try MusicFolder.delete(#require(MusicFolder.locate("a/Bài.ogg", in: root)))
    try MusicFolder.delete(#require(MusicFolder.locate("a/đôi.flac", in: root)))
    let left = Set(try files.contentsOfDirectory(atPath: root.appending(path: "a").path(percentEncoded: false)).map(\.precomposedStringWithCanonicalMapping))
    #expect(left == ["Bài.txt", "Bài 2.jpg", "Bài.remix.jpg", "cover.jpg", "đôi.mp3", "đôi.jpg"])
}

private func song(_ id: Int, artist: String = "A", added: String = "2026-01-01T00:00:00Z") throws -> MediaItem {
    try JSONDecoder().decode(MediaItem.self, from: Data(#"""
    {"item_id":"\#(id)","provider":"library","name":"Bài \#(id)","media_type":"track","uri":"library://track/\#(id)","date_added":"\#(added)",
     "artists":[{"item_id":"1","provider":"library","name":"\#(artist)"}]}
    """#.utf8))
}

@Test func mixesComeFromTheLibrary() throws {
    let songs = try (0..<100).map { try song($0, artist: $0 < 8 ? "Nhiều bài" : $0 < 40 ? "Unknown Artist" : "Lẻ \($0)", added: $0 == 99 ? "2026-12-31T00:00:00Z" : "2026-01-01T00:00:00Z") }
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    // 60 bài đầu đã nghe, số càng lớn càng lâu
    func played(_ item: MediaItem) -> Date? { Int(item.itemId)! < 60 ? now.addingTimeInterval(-Double(item.itemId)! * 3600) : nil }
    func build(_ day: Int) -> [Mix] {
        Mix.build(songs: songs, most: Array(songs[0..<3]), genres: [("Music", Array(songs[0..<30])), ("Pop", Array(songs[0..<12])), ("Nhạc trẻ", Array(songs[0..<12])),
                                                                  ("Rộng quá", Array(songs[0..<80])), ("Ít quá", Array(songs[0..<4]))], day: day,
                  isLiked: { Int($0.itemId)! % 10 == 0 }, lastPlayed: played)
    }
    let mixes = build(1)
    func ids(_ id: String, _ list: [Mix]) -> [String] { list.first { $0.id == id }?.tracks.map(\.itemId) ?? [] }
    #expect(ids("recent", mixes) == (0..<50).map(String.init))
    #expect(ids("again", mixes) == (50..<60).reversed().map(String.init))
    #expect(ids("new", mixes).count == 40 && ids("new", mixes).allSatisfy { Int($0)! >= 60 })
    #expect(ids("added", mixes).first == "99")
    #expect(Set(ids("liked", mixes)) == Set(stride(from: 0, to: 100, by: 10).map(String.init)))
    #expect(!mixes.contains { $0.id == "most" }, "ít bài quá thì không thành bộ")
    #expect(mixes.filter { $0.group == .genre }.count == 1, "bỏ chuyên mục YouTube, nhãn quá rộng, quá ít bài, hai nhãn cùng bài")
    #expect(mixes.filter { $0.group == .artist }.map(\.title) == ["Nhiều bài"])
    #expect(Set(mixes.map(\.id)).count == mixes.count && mixes.allSatisfy { $0.tracks.count <= Mix.length })
    #expect(ids("any", mixes) == ids("any", build(1)), "trong ngày giữ nguyên")
    #expect(ids("any", mixes) != ids("any", build(2)), "hôm sau đổi bộ mới")
}

@Test func mixDayFollowsLocalMidnight() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
    let midnight = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2))!
    #expect(Mix.dayNumber(midnight, calendar) == Mix.dayNumber(midnight.addingTimeInterval(-1), calendar) + 1)
    #expect(Mix.dayNumber(midnight, calendar) == Mix.dayNumber(midnight.addingTimeInterval(86399), calendar))
}
