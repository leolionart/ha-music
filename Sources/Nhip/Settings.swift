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
    static var player: String? {
        get { UserDefaults.standard.string(forKey: "player") }
        set { UserDefaults.standard.set(newValue, forKey: "player") }
    }
}
