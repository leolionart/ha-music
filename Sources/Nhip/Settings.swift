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
    /// Lần gần nhất app nhờ server quét bài mới.
    static var scannedAt: Date {
        get { Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "scanned.at")) }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "scanned.at") }
    }
    static var player: String? {
        get { UserDefaults.standard.string(forKey: "player") }
        set { UserDefaults.standard.set(newValue, forKey: "player") }
    }
}
