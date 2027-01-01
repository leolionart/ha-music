import Foundation

/// Một file nhạc trên server: mã nguồn nhạc và đường dẫn tính từ thư mục gốc của nguồn đó.
public struct FileRef: Hashable, Sendable {
    public let source: String
    public let path: String
    public init(source: String, path: String) { self.source = source; self.path = path }
}

/// Nguồn nhạc dạng thư mục trên server.
public struct FileSource: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
}

/// Tìm và xoá file nhạc trong thư mục của nguồn nhạc, khi máy này cũng mở được thư mục đó qua mạng.
public enum MusicFolder {
    /// File đi kèm một bài, cùng tên chỉ khác đuôi.
    static let extras: Set<String> = ["jpg", "jpeg", "png", "webp", "nfo", "lrc", "srt", "vtt", "description", "info.json"]
    static let audio: Set<String> = ["ogg", "opus", "oga", "m4a", "m4b", "mp4", "mp3", "flac", "wav", "aac", "aif", "aiff", "wma", "ape", "wv", "dsf", "dff", "alac", "webm", "mka"]

    /// Trả về nil nếu đường dẫn trỏ ra ngoài thư mục hoặc không phải một file nhạc có thật.
    public static func locate(_ path: String, in root: URL) -> URL? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        let file = root.appending(path: path, directoryHint: .notDirectory)
        guard audio.contains(file.pathExtension.lowercased()),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        // thư mục con có thể là liên kết trỏ ra ngoài
        let base = root.resolvingSymlinksInPath().path(percentEncoded: false)
        let real = file.resolvingSymlinksInPath().path(percentEncoded: false)
        return real.hasPrefix(base.hasSuffix("/") ? base : base + "/") ? file : nil
    }

    /// Xoá hẳn file nhạc, rồi dọn ảnh bìa, lời và thông tin cùng tên. Chỉ báo lỗi khi chưa xoá được file nhạc.
    public static func delete(_ file: URL) throws {
        let folder = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        try FileManager.default.removeItem(at: file)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let twins = names.compactMap { name -> (URL, String)? in
            let plain = name.precomposedStringWithCanonicalMapping
            guard plain.hasPrefix(stem + ".") else { return nil }
            return (folder.appending(path: name, directoryHint: .notDirectory), String(plain.dropFirst(stem.count + 1)).lowercased())
        }
        // còn bản nhạc khác cùng tên thì ảnh và lời là của bản đó
        guard !twins.contains(where: { audio.contains($0.1) }) else { return }
        for (url, suffix) in twins where extras.contains(suffix) { try? FileManager.default.removeItem(at: url) }
    }

    /// Thư mục khớp với nguồn nhạc: chính nó, hoặc một thư mục cha nếu người dùng chọn sâu quá.
    public static func root(from chosen: URL, holding paths: [String]) -> URL? {
        guard !paths.isEmpty else { return nil }
        var folder = chosen.standardizedFileURL
        for _ in 0..<4 {
            // thư viện có thể còn bài đã mất file, nên không đòi đủ hết
            if paths.count(where: { locate($0, in: folder) != nil }) * 2 >= paths.count { return folder }
            guard folder.pathComponents.count > 2 else { return nil }
            folder.deleteLastPathComponent()
        }
        return nil
    }
}

public enum YouTube {
    public static func page(_ id: String) -> URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }

    static func isId(_ text: some StringProtocol) -> Bool {
        text.utf8.count == 11 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 }
    }

    /// Mã video khi cả đoạn chữ là một link. Mô tả dài có lẫn link thì bỏ qua, vì hay là link của bài khác.
    static func id(link: String) -> String? {
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), let host = parts.host?.lowercased() else { return nil }
        let id: String?
        switch host {
        case "youtu.be": id = String(parts.path.dropFirst())
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
            id = parts.path == "/watch" ? parts.queryItems?.first { $0.name == "v" }?.value
                : parts.path.hasPrefix("/shorts/") ? String(parts.path.dropFirst(8)) : nil
        default: id = nil
        }
        return id.flatMap { isId($0) ? $0 : nil }
    }
}
