import Foundation

/// Một bộ nhạc phát nhanh ở trang Radio, dựng từ thư viện.
public struct Mix: Identifiable, Hashable, Sendable {
    public enum Group: Sendable { case daily, genre, artist }

    public let id: String
    public let group: Group
    public let title: String
    public let detail: String
    public let tracks: [MediaItem]

    public static func == (a: Mix, b: Mix) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Xáo bài theo ngày: trong ngày mở lại vẫn thấy bộ cũ, hôm sau có bộ mới.
private struct DayShuffle: RandomNumberGenerator {
    private var state: UInt64

    init(_ day: Int, _ name: String) {
        // hashValue đổi sau mỗi lần mở app nên phải tự tính
        state = name.utf8.reduce(UInt64(bitPattern: Int64(day)) &+ 14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension MediaItem {
    /// Nhãn không nói gì về kiểu nhạc, radio dựng từ nó gần như trộn ngẫu nhiên.
    public var isBroadGenre: Bool { mediaType == "genre" && Mix.notGenres.contains(name.lowercased()) }
}

extension Mix {
    public static let length = 50

    /// Chuyên mục của YouTube, yt-dlp ghi vào thẻ thể loại; không nói gì về kiểu nhạc.
    static let notGenres: Set<String> = [
        "music", "people & blogs", "entertainment", "education", "film & animation", "gaming", "howto & style", "news & politics",
        "science & technology", "sports", "travel & events", "autos & vehicles", "comedy", "nonprofits & activism", "pets & animals",
    ]
    private static let nobody: Set<String> = ["", "[unknown]", "unknown", "unknown artist", "various artists"]

    public static func dayNumber(_ date: Date, _ calendar: Calendar = .current) -> Int {
        Int((calendar.startOfDay(for: date).timeIntervalSinceReferenceDate + Double(calendar.timeZone.secondsFromGMT(for: date))) / 86400)
    }

    /// `songs` là cả thư viện, `most` xếp theo số lần nghe. Bộ nào quá ít bài thì bỏ.
    public static func build(songs: [MediaItem], most: [MediaItem], genres: [(name: String, songs: [MediaItem])], day: Int,
                             isLiked: (MediaItem) -> Bool, lastPlayed: (MediaItem) -> Date?) -> [Mix] {
        func shuffled(_ list: [MediaItem], _ id: String) -> [MediaItem] {
            var order = DayShuffle(day, id)
            return list.shuffled(using: &order)
        }
        var all: [Mix] = []
        func add(_ id: String, _ group: Group, _ title: String, _ detail: String, _ tracks: [MediaItem], least: Int = 5) {
            if tracks.count >= least { all.append(Mix(id: id, group: group, title: title, detail: detail, tracks: Array(tracks.prefix(length)))) }
        }

        let heard = songs.compactMap { song in lastPlayed(song).map { (song, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
        add("recent", .daily, "Nghe gần đây", "Bài vừa nghe xếp trước", heard)
        add("most", .daily, "Nghe nhiều nhất", "Những bài quen tai", shuffled(Array(most.prefix(length)), "most"))
        add("liked", .daily, "Bài yêu thích", "Trộn mới mỗi ngày", shuffled(songs.filter(isLiked), "liked"))
        add("again", .daily, "Lâu chưa nghe lại", "Từng nghe rồi bỏ quên", Array(heard.dropFirst(length).reversed()))
        add("new", .daily, "Chưa nghe bao giờ", "Khám phá trong thư viện", shuffled(songs.filter { lastPlayed($0) == nil }, "new"))
        add("added", .daily, "Mới thêm", "Bài vừa vào thư viện", songs.filter { $0.addedAt != nil }.sorted { $0.addedAt! > $1.addedAt! })
        add("any", .daily, "Trộn cả thư viện", "Ngẫu nhiên, đổi mỗi ngày", shuffled(songs, "any"))

        var seen: [Set<String>] = []
        for genre in genres.sorted(by: { ($0.songs.count, $1.name) > ($1.songs.count, $0.name) }) {
            let uris = Set(genre.songs.map(\.uri))
            // gần như cả thư viện thì không phải một kiểu nhạc; hai nhãn cùng bài thì giữ một
            guard !notGenres.contains(genre.name.lowercased()), Double(uris.count) < Double(songs.count) * 0.6, !seen.contains(uris) else { continue }
            seen.append(uris)
            add("genre/\(genre.name)", .genre, genre.name, "\(uris.count) bài", shuffled(genre.songs.sorted { $0.uri < $1.uri }, genre.name))
        }

        var artists: [String: [MediaItem]] = [:]
        for song in songs { for name in Set((song.artists ?? []).map(\.name)) where !nobody.contains(name.lowercased()) { artists[name, default: []].append(song) } }
        let ranked = artists.filter { $0.value.count >= 5 }.map { name, songs in
            (name, songs, score: songs.reduce(0) { $0 + 1 + (lastPlayed($1) == nil ? 0 : 1) + (isLiked($1) ? 2 : 0) })
        }
        for (name, songs, _) in ranked.sorted(by: { ($0.score, $1.0) > ($1.score, $0.0) }).prefix(12) {
            add("artist/\(name)", .artist, name, "\(songs.count) bài", shuffled(songs, name))
        }
        return all
    }
}
