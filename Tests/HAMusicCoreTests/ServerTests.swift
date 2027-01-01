import Foundation
import Testing
@testable import HAMusicCore

private let env = ProcessInfo.processInfo.environment

/// Chạy thẳng với Music Assistant trong LAN, nên test phải trả server về như cũ kể cả khi lỗi giữa chừng:
/// chỉ phát ra loa câm của `withSpeaker`, đổi dấu thích/xoá trong `keepingMarks`, thứ tạo ra thì xoá qua `cleaning`.
/// HAMUSIC_TEST_SERVER, HAMUSIC_TEST_TOKEN; cần playlist sửa được có ít nhất 3 bài.
@Suite(.serialized, .enabled(if: env["HAMUSIC_TEST_SERVER"] != nil))
@MainActor struct ServerTests {
    private func connect() async throws -> Client {
        let client = Client(address: try #require(ServerAddress(env["HAMUSIC_TEST_SERVER"]!)))
        try await client.open()
        try await client.authenticate(token: env["HAMUSIC_TEST_TOKEN"] ?? "")
        return client
    }

    private func playlist(_ client: Client) async throws -> (MediaItem, [MediaItem]) {
        for list in try await client.library(.playlist) where list.isEditable == true {
            let tracks = try await client.tracks(in: list)
            if tracks.count >= 3 { return (list, tracks) }
        }
        throw URLError(.fileDoesNotExist)
    }

    private func cleaning(_ cleanup: () async throws -> Void, _ body: () async throws -> Void) async throws {
        do { try await body() } catch {
            try? await cleanup()
            throw error
        }
        try await cleanup()
    }

    /// Trả dấu thích / đã xoá của các mục về đúng như trước.
    private func keepingMarks(_ client: Client, _ items: [MediaItem], _ body: () async throws -> Void) async throws {
        var marks: [(MediaItem, Bool?)] = []
        for item in items { marks.append((item, try await client.item(uri: item.uri).favorite)) }
        try await cleaning({
            for (item, mark) in marks {
                try await client.run("music/favorites/set_item", ["item": item.uri, "favorite": mark.map { $0 as Any } ?? NSNull()])
            }
        }, body)
    }

    private func removePlaylists(_ client: Client, named name: String) async throws {
        for list in try await client.library(.playlist) where list.name.hasPrefix(name) && list.isKeptByServer {
            try await client.removeFromLibrary(list)
        }
    }

    /// Một loa câm trên máy này, xong thì gỡ hẳn khỏi server.
    private func withSpeaker(_ client: Client, _ body: (LocalPlayer, String) async throws -> Void) async throws {
        let id = "ha-music-test-" + UUID().uuidString.prefix(6)
        let local = LocalPlayer(id: id, name: "Máy thử", volume: 50, silent: true)
        func speaker() async throws -> Player? { try await client.list("players/all", of: Player.self).first { $0.clientId == id } }
        var known: String?
        try await cleaning({
            await local.stop()
            let stopped = ContinuousClock.now
            var gone = false
            while !gone, stopped.duration(to: .now) < .seconds(15) {
                try await Task.sleep(for: .milliseconds(300))
                gone = try await speaker()?.available != true
            }
            #expect(gone)
            // server có thể đã tự bỏ loa này
            if let known { try? await client.run("players/remove", ["player_id": known]) }
            #expect(try await speaker() == nil, "còn sót loa thử trên server")
        }) {
            await local.start(address: try #require(ServerAddress(env["HAMUSIC_TEST_SERVER"]!)), token: env["HAMUSIC_TEST_TOKEN"]!)
            for _ in 0..<40 where known == nil {
                try await Task.sleep(for: .milliseconds(200))
                if let found = try await speaker(), found.available { known = found.id }
            }
            try await body(local, try #require(known))
        }
    }

    @Test func badTokenIsAuthError() async throws {
        let client = Client(address: ServerAddress(env["HAMUSIC_TEST_SERVER"]!)!)
        try await client.open()
        defer { client.close() }
        #expect(client.schema > 0)
        do { try await client.authenticate(token: "sai"); Issue.record("token sai vẫn vào được") }
        catch let error as ServerError { #expect(error.isAuth, "mã lỗi \(error.code)") }
    }

    @Test func passwordLogin() async throws {
        guard let user = env["HAMUSIC_TEST_USER"], let password = env["HAMUSIC_TEST_PASSWORD"] else { return }
        let client = Client(address: ServerAddress(env["HAMUSIC_TEST_SERVER"]!)!)
        try await client.open()
        defer { client.close() }
        try await client.authenticate(token: try await client.login(username: user, password: password))
        await #expect(throws: (any Error).self) { try await client.login(username: user, password: "sai") }
    }

    @Test func favoriteRoundTripFromPlaylistItem() async throws {
        let client = try await connect()
        defer { client.close() }
        let track = try await playlist(client).1[0]
        func isFavorite() async throws -> Bool {
            try await client.library(.track, favorite: true).contains { $0.isSame(as: track) }
        }
        try await keepingMarks(client, [track]) {
            try await client.setFavorite(track, true)
            #expect(try await isFavorite())
            try await client.setFavorite(track, false)
            #expect(try await !isFavorite())
        }
    }

    @Test func searchOneService() async throws {
        let client = try await connect()
        defer { client.close() }
        #expect(try await client.searchTracks("track", on: "khong-co") == nil)
        // chỉ có khi server nối YouTube Music
        guard let found = try await client.searchTracks("drill") else { return }
        #expect(found.count > 5)
        #expect(found.allSatisfy { $0.kind == .track && $0.aliases.contains { $0.hasPrefix("ytmusic") } })
    }

    @Test func searchAndArtwork() async throws {
        let client = try await connect()
        defer { client.close() }
        let track = try await playlist(client).1[0]
        let found = try await client.search(track.name)
        #expect(found.tracks.contains { $0.isSame(as: track) })
        let url = try #require(track.artwork.flatMap { client.address.imageURL($0, pixels: 68) })
        let (data, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200 && data.count > 100)
    }

    @Test func playbackCommands() async throws {
        let client = try await connect()
        defer { client.close() }
        let (list, tracks) = try await playlist(client)
        try await withSpeaker(client) { _, queue in
            func state() async throws -> PlayQueue { try await client.get("player_queues/get", ["queue_id": queue], as: PlayQueue.self) }
            func wait(_ what: String, _ check: (PlayQueue) -> Bool) async throws {
                for _ in 0..<40 {
                    if check(try await state()) { return }
                    try await Task.sleep(for: .milliseconds(250))
                }
                Issue.record("quá thời gian chờ: \(what)")
            }
            var events: Set<String> = []
            client.onEvent = { events.insert($0.name) }
            try await client.play([list.uri], on: queue, option: .replace, startItem: tracks[1].uri)
            try await wait("phát đúng bài đã chọn") { $0.isPlaying && $0.current?.media?.isSame(as: tracks[1]) == true }
            try await client.run("players/cmd/seek", ["player_id": queue, "position": 40])
            try await wait("tua") { Progress(queue: $0).elapsed >= 39 }
            try await client.run("players/cmd/next", ["player_id": queue])
            try await wait("bài kế") { $0.current?.media?.isSame(as: tracks[2]) == true }
            try await client.run("players/cmd/play_pause", ["player_id": queue])
            try await wait("tạm dừng") { !$0.isPlaying }
            try await client.run("players/cmd/play_pause", ["player_id": queue])
            try await wait("phát lại") { $0.isPlaying }
            for mode in ["all", "one", "off"] {
                try await client.run("player_queues/repeat", ["queue_id": queue, "repeat_mode": mode])
                try await wait("lặp \(mode)") { $0.repeatMode == mode }
            }
            try await client.run("player_queues/shuffle", ["queue_id": queue, "shuffle_enabled": true])
            try await wait("trộn bài") { $0.shuffle }
            try await client.run("player_queues/shuffle", ["queue_id": queue, "shuffle_enabled": false])
            try await client.play([tracks[0].uri], on: queue, option: .next)
            #expect(try await !client.list("player_queues/items", ["queue_id": queue, "limit": 50, "offset": 0], of: QueueItem.self).isEmpty)
            #expect(events.contains("queue_updated") && events.contains("player_updated"))
        }
    }

    @Test func playlistLifecycle() async throws {
        let client = try await connect()
        defer { client.close() }
        let source = Array(try await client.library(.track).prefix(4))
        try #require(source.count == 4)
        let name = "Thử \(UUID().uuidString.prefix(6))"
        try await cleaning({ try await removePlaylists(client, named: name) }) {
            let list = try await client.createPlaylist(name)
            #expect(list.origin == .mine && list.provider == "library")
            func songs() async throws -> [MediaItem] { try await client.tracks(in: list) }
            func same(_ a: [MediaItem], _ b: [MediaItem]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.isSame(as: $1) } }
            // lệnh chạy nền trên server, xong hàm là phải thấy ngay kết quả
            try await client.add(source.map(\.uri), toPlaylist: list)
            var now = try await songs()
            #expect(same(now, source) && now.compactMap(\.position) == [1, 2, 3, 4])
            try await client.add([source[0].uri], toPlaylist: list)
            #expect(try await songs().count == 4, "bài đã có không bị thêm lần hai")
            try await client.move(now[0], to: 3, inPlaylist: list)
            now = try await songs()
            #expect(same(now, [source[1], source[2], source[0], source[3]]))
            try await client.remove([now[1], now[3]], fromPlaylist: list)
            #expect(same(try await songs(), [source[1], source[0]]))
            // danh sách cũ trên màn hình không được làm mất nhầm bài
            await #expect(throws: (any Error).self) { try await client.remove([now[2]], fromPlaylist: list) }
            #expect(try await songs().count == 2)
            try await client.rename(list, to: name + " mới")
            let renamed = try #require(try await client.library(.playlist).first { $0.uri == list.uri })
            #expect(renamed.name == name + " mới" && renamed.origin == .mine)
            #expect(try await songs().count == 2)
            try await client.removeFromLibrary(list)
            #expect(try await !client.library(.playlist).contains { $0.uri == list.uri })
        }
    }

    @Test func shuffleStillStartsWithChosenSong() async throws {
        let client = try await connect()
        defer { client.close() }
        let songs = try await client.library(.track).map(\.uri)
        try await withSpeaker(client) { _, queue in
            try await client.run("player_queues/shuffle", ["queue_id": queue, "shuffle_enabled": true])
            // nhiều lần vì xáo ngẫu nhiên đôi khi vẫn trúng
            for index in 0..<4 {
                try await client.play(Array(songs[index...]), on: queue, option: .replace, startItem: songs[index])
                let state = try await client.get("player_queues/get", ["queue_id": queue], as: PlayQueue.self)
                #expect(state.shuffle && state.current?.media?.uri == songs[index])
            }
            try await client.run("player_queues/shuffle", ["queue_id": queue, "shuffle_enabled": false])
            try await client.run("player_queues/stop", ["queue_id": queue])
        }
    }

    /// Bộ nhạc ở trang Radio phát đúng bài đầu, và server nhận đủ danh sách.
    @Test func mixPlays() async throws {
        let client = try await connect()
        defer { client.close() }
        let songs = try await client.library(.track)
        let mix = try #require(Mix.build(songs: songs, most: [], genres: [], day: 1, isLiked: { $0.favorite == true }, lastPlayed: \.playedAt).first { $0.id == "any" })
        try await withSpeaker(client) { _, queue in
            try await client.play(mix.tracks.map(\.uri), on: queue, option: .replace)
            try await Task.sleep(for: .seconds(2))
            let state = try await client.get("player_queues/get", ["queue_id": queue], as: PlayQueue.self)
            #expect(state.isPlaying && state.current?.media?.isSame(as: mix.tracks[0]) == true)
            let items = try await client.list("player_queues/items", ["queue_id": queue, "limit": 100, "offset": 0], of: QueueItem.self)
            #expect(items.count >= mix.tracks.count)
            try await client.run("player_queues/stop", ["queue_id": queue])
        }
    }

    /// Bài chỉ có nhãn chung chung như "Music" thì radio dựng theo nghệ sĩ; nghệ sĩ chỉ có một bài mới dùng nhãn đó.
    @Test func radioFallsBackToArtist() async throws {
        let client = try await connect()
        defer { client.close() }
        var songs: [MediaItem] = []
        repeat { songs += try await client.library(.track, offset: songs.count) } while !songs.isEmpty && songs.count % Client.pageSize == 0
        let counts = Dictionary(songs.flatMap { Set(($0.artists ?? []).compactMap(\.uri)) }.map { ($0, 1) }, uniquingKeysWith: +)
        func vague(_ least: Int, _ most: Int) async throws -> MediaItem? {
            for song in songs where (least...most).contains((song.artists ?? []).compactMap { $0.uri.flatMap { counts[$0] } }.max() ?? 0) {
                let genres = try await client.genres(of: song)
                if !genres.isEmpty, genres.allSatisfy(\.isBroadGenre) { return song }
            }
            return nil
        }
        let known = try #require(try await vague(3, .max)), lonely = try #require(try await vague(1, 1))
        #expect(try await client.radioSeed(for: lonely)?.isBroadGenre != false)
        let seed = try #require(try await client.radioSeed(for: known))
        #expect(seed.kind == .artist && known.artists?.contains { $0.uri == seed.uri } == true)
        // bài trong playlist mang mã của file chứ không phải mã thư viện
        if let alias = known.aliases.first(where: { $0.hasPrefix("filesystem") }), case let file = try await client.item(uri: alias) {
            #expect(try await client.radioSeed(for: file)?.uri == seed.uri)
        }
        try await withSpeaker(client) { _, queue in
            try await client.play([Client.radioURI(seed)], on: queue, option: .replace)
            try await Task.sleep(for: .seconds(2))
            let state = try await client.get("player_queues/get", ["queue_id": queue], as: PlayQueue.self)
            let items = try await client.list("player_queues/items", ["queue_id": queue, "limit": 50, "offset": 0], of: QueueItem.self)
            #expect(state.isRadio && state.isPlaying)
            #expect(items.contains { $0.media?.artists?.contains { $0.name == seed.name } == true })
            try await client.run("player_queues/clear", ["queue_id": queue])
        }
    }

    @Test func thisMacPlaysAsSpeaker() async throws {
        let client = try await connect()
        defer { client.close() }
        try await withSpeaker(client) { local, player in
            let songs = try await client.library(.track)
            let own = songs.filter { !$0.aliases.contains { $0.hasPrefix("test") } }
            let song = try #require(own.first { $0.bestFormat?.quality == nil })
            try await client.play([song.uri], on: player, option: .replace)
            try await Task.sleep(for: .seconds(4))
            var state = await local.current()
            #expect(state.connected && state.framesPlayed > 48000 && state.peak > 0.01)
            #expect(abs(try #require(state.drift)) < 10)
            // tua: vẫn phải có tiếng và đúng giờ
            try await client.run("players/cmd/seek", ["player_id": player, "position": 40])
            try await client.run("players/cmd/volume_set", ["player_id": player, "volume_level": 33])
            try await Task.sleep(for: .seconds(3))
            let sought = await local.current()
            #expect(sought.framesPlayed > state.framesPlayed + 48000 && sought.volume == 33)
            #expect(abs(try #require(sought.drift)) < 10)
            // bài Hi-Res phải tới máy đúng tần số gốc
            if let hires = own.first(where: { $0.bestFormat?.sampleRate == 96000 }) {
                try await client.play([hires.uri], on: player, option: .replace)
                try await Task.sleep(for: .seconds(3))
                let high = await local.current()
                #expect(high.rate == 96000 && high.bits == 24 && high.framesPlayed > sought.framesPlayed + 96000)
            }
            try await client.run("players/cmd/pause", ["player_id": player])
            try await Task.sleep(for: .seconds(1))
            state = await local.current()
            try await Task.sleep(for: .seconds(1))
            #expect(await local.current().framesPlayed == state.framesPlayed)
            #expect(await local.current().drift == nil)
        }
    }

    @Test func similarAndRadio() async throws {
        // cần provider `test`, không có trên server trong LAN nên bình thường bỏ qua
        guard let queue = env["HAMUSIC_TEST_RADIO_PLAYER"] else { return }
        let client = try await connect()
        defer { client.close() }
        let all = try await client.library(.track)
        let seed = try #require(all.first { $0.aliases.contains { $0.hasPrefix("test") } })
        let local = try #require(all.first { !$0.aliases.contains { $0.hasPrefix("test") } })
        #expect(try await !client.similar(to: seed, limit: 5).isEmpty)
        #expect(try await client.similar(to: local, limit: 5).isEmpty)
        func state() async throws -> PlayQueue { try await client.get("player_queues/get", ["queue_id": queue], as: PlayQueue.self) }
        try await client.play([seed.uri], on: queue, option: .replace)
        try await Task.sleep(for: .seconds(2))
        let before = try await state()
        #expect(!before.isRadio)
        try await client.play([Client.radioURI(seed)], on: queue, option: .replaceNext)
        try await Task.sleep(for: .seconds(1))
        let after = try await state()
        #expect(after.isRadio && after.isPlaying && after.current?.id == before.current?.id, "radio không được ngắt bài đang nghe")
        #expect(try await client.list("player_queues/items", ["queue_id": queue, "limit": 50, "offset": 0], of: QueueItem.self).count > 5)
        try await client.play([seed.uri], on: queue, option: .replace)
        try await client.run("player_queues/autoplay", ["queue_id": queue, "autoplay_enabled": false])
        #expect(try await !state().autoplay)
        try await client.run("player_queues/autoplay", ["queue_id": queue, "autoplay_enabled": true])
        #expect(try await state().autoplay)
    }

    /// Bài của nguồn không có gợi ý: gắn thể loại xong thì có bài cùng style, và radio chỉ lấy bài cùng thể loại.
    @Test func genreDrivesSimilarAndSavedRadio() async throws {
        guard let queue = env["HAMUSIC_TEST_RADIO_PLAYER"] else { return }
        let client = try await connect()
        defer { client.close() }
        let songs = Array(try await client.library(.track).filter { !$0.aliases.contains { $0.hasPrefix("test") } }.prefix(6))
        try #require(songs.count == 6)
        for song in songs { #expect(try await client.radioSeed(for: song)?.mediaType != "genre") }
        let genre = try await client.genre(named: "Drill \(UUID().uuidString.prefix(6))")
        #expect(try await client.genre(named: genre.name.uppercased()).itemId == genre.itemId, "không tạo trùng thể loại")
        for song in songs { try await client.tag(song, add: [genre]) }
        #expect(try await client.genres().contains { $0.itemId == genre.itemId })
        #expect(try await client.genres(of: songs[0]).map(\.itemId) == [genre.itemId])
        #expect(Set(try await client.similar(to: songs[0]).map(\.uri)) == Set(songs.dropFirst().map(\.uri)))
        #expect(try await client.library(.track, filter: LibraryFilter(genre: genre.itemId)).count == 6)

        let seed = try #require(try await client.radioSeed(for: songs[0]))
        #expect(seed.itemId == genre.itemId)
        try await client.saveRadio(seed)
        let radio = try #require(try await client.library(.playlist).first { $0.isSavedRadio && $0.title == genre.name })
        #expect(radio.origin == .saved && radio.isDynamic)
        try await client.play([radio.uri], on: queue, option: .replace)
        try await Task.sleep(for: .seconds(2))
        let items = try await client.list("player_queues/items", ["queue_id": queue, "limit": 50, "offset": 0], of: QueueItem.self)
        let known = Set(songs.map(\.name))
        #expect(items.count >= 3 && items.allSatisfy { known.contains($0.media?.name ?? "") }, "radio lẫn bài khác: \(items.map(\.title))")
        try await client.run("player_queues/clear", ["queue_id": queue])
        try await client.removeFromLibrary(radio)

        try await client.tag(songs[0], add: [], remove: [genre])
        #expect(try await client.genres(of: songs[0]).isEmpty)
        try await client.tag(songs[0], add: [genre])
        #expect(try await client.genres(of: songs[0]).count == 1, "gỡ rồi vẫn gắn lại được")
        for song in songs { try await client.tag(song, add: [], remove: [genre]) }
        try await client.removeFromLibrary(genre)
    }

    @Test func scanAnnouncesCompletionAndDatesArePresent() async throws {
        let client = try await connect()
        defer { client.close() }
        var finished = false
        client.onEvent = { if $0.name == "music_sync_completed" { finished = true } }
        #expect(try await client.scan(localOnly: true))
        for _ in 0..<200 where !finished { try await Task.sleep(for: .milliseconds(100)) }
        #expect(finished)
        let songs = try await client.library(.track, filter: LibraryFilter(sort: .recent))
        #expect(songs.allSatisfy { $0.addedAt != nil })
        #expect(songs.first?.playedAt != nil)
    }

    /// Bài và playlist đã xoá phải ở yên trong mục Đã xoá sau khi server quét lại, và khôi phục được.
    @Test func erasedStaysErasedAfterSync() async throws {
        let client = try await connect()
        defer { client.close() }
        let all = try await client.library(.track)
        let song = try #require(all.first { $0.favorite == nil && !$0.aliases.contains { $0.hasPrefix("test") } })
        let fromFile = try await client.library(.playlist).first { $0.origin == .mine && !$0.isKeptByServer && $0.favorite == nil }
        let name = "Xoá thử \(UUID().uuidString.prefix(6))"
        try await cleaning({ try await removePlaylists(client, named: name) }) {
            try await keepingMarks(client, [song] + (fromFile.map { [$0] } ?? [])) {
                let list = try await client.createPlaylist(name)
                #expect(list.isKeptByServer)
                try await client.add([song.uri] + all.filter { !$0.isSame(as: song) }.prefix(2).map(\.uri), toPlaylist: list)

                try await client.erase(song)
                if let fromFile { try await client.erase(fromFile) }
                #expect(try await client.drop(song, fromPlaylist: list))
                #expect(try await !client.drop(song, fromPlaylist: list))
                #expect(try await client.tracks(in: list).count == 2)
                try await client.erase(list)

                try await client.run("music/sync")
                try await Task.sleep(for: .seconds(10))
                #expect(try await client.library(.track, favorite: false).contains { $0.isSame(as: song) && $0.favorite == false })
                #expect(try await client.item(uri: song.uri).favorite == false)
                let playlists = try await client.library(.playlist)
                #expect(!playlists.contains { $0.uri == list.uri || $0.name == list.name })
                if let fromFile { #expect(playlists.first { $0.isSame(as: fromFile) }?.favorite == false) }

                try await client.restore(song)
                if let fromFile { try await client.restore(fromFile) }
                #expect(try await client.item(uri: song.uri).favorite == nil)
                if let fromFile { #expect(try await client.item(uri: fromFile.uri).favorite == nil) }
            }
        }
    }

    @Test func librarySorting() async throws {
        let client = try await connect()
        defer { client.close() }
        for kind in MediaKind.allCases {
            for sort in LibraryFilter.Sort.allCases where sort != .artist || kind == .track || kind == .album {
                _ = try await client.library(kind, filter: LibraryFilter(sort: sort))
            }
        }
        let played = try await client.library(.track, filter: LibraryFilter(playedOnly: true)).count
        #expect(try await played < client.library(.track).count)
    }

    @Test func volume() async throws {
        guard let id = env["HAMUSIC_TEST_VOLUME_PLAYER"] else { return }
        let client = try await connect()
        defer { client.close() }
        try await client.run("players/cmd/volume_set", ["player_id": id, "volume_level": 33])
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await client.list("players/all", of: Player.self).first { $0.id == id }?.volume == 33)
    }
}
