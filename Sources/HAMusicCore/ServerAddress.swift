import Foundation

public struct ServerAddress: Equatable, Sendable {
    public let base: URL

    /// Nhận cả `music.example.org`, `http://192.168.1.2:8095/` lẫn link chép từ trình duyệt (`…/#/home`).
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = (Self.isLocal(text) ? "http://" : "https://") + text }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.fragment = nil
        parts.query = nil
        parts.user = nil
        parts.password = nil
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url else { return nil }
        base = url
    }

    private static func isLocal(_ text: String) -> Bool {
        let host = text.split(whereSeparator: { ":/".contains($0) }).first.map(String.init) ?? text
        return host == "localhost" || host.hasSuffix(".local") || host.allSatisfy { $0.isNumber || $0 == "." }
    }

    public var webSocket: URL { socket("/ws") }
    /// Cổng để máy này làm loa.
    var sendspin: URL { socket("/sendspin") }

    private func socket(_ path: String) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        parts.path += path
        return parts.url!
    }

    /// Server chỉ nhận các cỡ ảnh cố định.
    public static func imageSize(forPixels pixels: Int) -> Int {
        [80, 160, 256, 512, 1024].first { $0 >= pixels } ?? 1024
    }

    public func imageURL(_ image: ItemImage, pixels: Int) -> URL? {
        if let id = image.proxyId {
            return URL(string: "\(base.absoluteString)/imageproxy/\(id)?size=\(Self.imageSize(forPixels: pixels))")
        }
        return image.remotelyAccessible == true ? URL(string: image.path) : nil
    }
}
