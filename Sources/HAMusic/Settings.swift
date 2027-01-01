import Foundation
import Security

/// Địa chỉ server nằm trong UserDefaults, token nằm trong Keychain của riêng app.
enum Credentials {
    private static let service = "studio.naai.nhip"

    private static func query(_ server: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: server]
    }

    static func token(for server: String) -> String? {
        var q = query(server)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String, for server: String) throws {
        remove(for: server)
        var q = query(server)
        q[kSecValueData] = Data(token.utf8)
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func remove(for server: String) { SecItemDelete(query(server) as CFDictionary) }

    // MARK: Chuyển token khi cập nhật

    // Chứng chỉ tự tạo không có Team ID nên Keychain ghi nhớ quyền theo mã băm của từng bản: bản mới đọc mục do bản cũ tạo
    // là macOS lại hỏi mật khẩu. Vì vậy bản cũ gọi bản mới chạy ngầm một lần để tự lưu token; token chỉ đi qua đường ống, không ra file.
    static let adoptFlag = "--adopt-token"
    private struct Handover: Codable { let server, token: String }

    /// Phía bản cũ. Bản mới không xoá được mục của bản cũ nên phải xoá trước; bản mới lưu hỏng thì bản cũ lưu lại,
    /// cùng lắm macOS hỏi mật khẩu một lần. Trả về true khi bản mới đã lưu xong.
    static func handOver(_ token: String, for server: String, to executable: URL) async -> Bool {
        remove(for: server)
        if await give(token, for: server, to: executable) { return true }
        try? save(token, for: server)
        return false
    }

    private static func give(_ token: String, for server: String, to executable: URL) async -> Bool {
        guard let data = try? JSONEncoder().encode(Handover(server: server, token: token)) else { return false }
        let helper = Process(), pipe = Pipe()
        helper.executableURL = executable
        helper.arguments = [adoptFlag]
        helper.standardInput = pipe
        // bản mới thoát sớm thì chỉ báo lỗi ghi, không kéo app này chết theo
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try helper.run()
            try pipe.fileHandleForWriting.write(contentsOf: data)
            try pipe.fileHandleForWriting.close()
        } catch {
            if helper.isRunning { helper.terminate() }
            return false
        }
        for _ in 0..<100 where helper.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        guard !helper.isRunning else { helper.terminate(); return false }
        return helper.terminationStatus == 0
    }

    /// Phía bản mới: đọc token từ đầu vào chuẩn rồi lưu, để chính nó là chủ của mục trong Keychain.
    static func adopt() -> Bool {
        guard let data = try? FileHandle.standardInput.readToEnd(), let given = try? JSONDecoder().decode(Handover.self, from: data) else { return false }
        return (try? save(given.token, for: given.server)) != nil
    }
}

enum Saved {
    static var server: String? {
        get { UserDefaults.standard.string(forKey: "server") }
        set { UserDefaults.standard.set(newValue, forKey: "server") }
    }
    /// Mã cố định để server nhận ra máy này là cùng một loa sau mỗi lần mở app.
    static var localId: String {
        if let id = UserDefaults.standard.string(forKey: "local.id") { return id }
        let id = "ha-music-" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: "local.id")
        return id
    }
    static var localVolume: Int {
        get { UserDefaults.standard.object(forKey: "local.volume") as? Int ?? 80 }
        set { UserDefaults.standard.set(newValue, forKey: "local.volume") }
    }
    /// Đã chuyển sang phát trên máy này lần đầu hay chưa.
    static var localOffered: Bool {
        get { UserDefaults.standard.bool(forKey: "local.offered") }
        set { UserDefaults.standard.set(newValue, forKey: "local.offered") }
    }
    /// Bản app đã đăng ký tiến trình ngầm chờ phím Play.
    static var playKeyVersion: String? {
        get { UserDefaults.standard.string(forKey: "playkey.version") }
        set { UserDefaults.standard.set(newValue, forKey: "playkey.version") }
    }
    /// Lần gần nhất app nhờ server quét bài mới.
    static var scannedAt: Date {
        get { Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "scanned.at")) }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "scanned.at") }
    }
    /// Thư mục của từng nguồn nhạc mà máy này mở được, lưu dạng bookmark để macOS tự nối lại ổ mạng khi cần.
    static var folders: [String: Data] {
        get { UserDefaults.standard.dictionary(forKey: "music.folders") as? [String: Data] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "music.folders") }
    }
    /// Mã của các bài, album… đã bắt đầu radio, mới nhất đứng đầu.
    static var radios: [String] {
        get { UserDefaults.standard.stringArray(forKey: "radios") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "radios") }
    }
    static var player: String? {
        get { UserDefaults.standard.string(forKey: "player") }
        set { UserDefaults.standard.set(newValue, forKey: "player") }
    }
}
