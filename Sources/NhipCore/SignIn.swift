import Foundation
import Network

/// Đăng nhập qua trình duyệt (RFC 8252): server trả trình duyệt về một cổng chỉ mở trên máy này.
public enum SignIn {
    private struct Info: Decodable { let server_id: String }
    private struct Provider: Decodable { let provider_id: String; let requires_redirect: Bool? }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await URLSession.shared.data(for: request).0
    }

    static func isMusicAssistant(_ base: URL) async -> Bool {
        guard let data = try? await get(base.appending(path: "info")) else { return false }
        return (try? JSONDecoder().decode(Info.self, from: data)) != nil
    }

    /// Server có cho đăng nhập bằng Home Assistant không.
    public static func supportsHomeAssistant(_ address: ServerAddress) async throws -> Bool {
        let data = try await get(address.base.appending(path: "auth/providers"))
        return try JSONDecoder().decode([Provider].self, from: data).contains { $0.provider_id == "homeassistant" }
    }

    private struct Authorization: Decodable, Sendable { let authorization_url: String?; let error: String? }

    /// Mở trang đăng nhập bằng `open`, chờ trình duyệt quay lại rồi trả token.
    @MainActor
    public static func withHomeAssistant(_ address: ServerAddress, open: (URL) -> Void) async throws -> String {
        let listener = CallbackListener()
        defer { listener.stop() }
        let returnURL = try await listener.start()
        let client = Client(address: address)
        try await client.open()
        defer { client.close() }
        let answer = try await client.get("auth/authorization_url", ["provider_id": "homeassistant", "return_url": returnURL.absoluteString], as: Authorization.self)
        guard let page = answer.authorization_url.flatMap(URL.init), ["http", "https"].contains(page.scheme) else {
            throw ServerError(code: 0, message: answer.error ?? "Server chưa bật đăng nhập bằng Home Assistant.")
        }
        open(page)
        return try await listener.token()
    }
}

/// Nhận đúng một lần quay lại của trình duyệt. Đường dẫn có chuỗi ngẫu nhiên nên trang web khác không giả được.
@MainActor
final class CallbackListener {
    private var listener: NWListener?
    private let path = "/callback/" + UUID().uuidString.lowercased()
    private var waiting: CheckedContinuation<String, Error>?
    private var result: Result<String, Error>?
    private var timeout: Task<Void, Never>?

    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                self?.read(connection, Data())
            }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var pending: CheckedContinuation<UInt16, Error>? = continuation
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: pending?.resume(returning: listener.port?.rawValue ?? 0); pending = nil
                case .failed(let error): pending?.resume(throwing: error); pending = nil
                case .cancelled: pending?.resume(throwing: CancellationError()); pending = nil
                default: break
                }
            }
            listener.start(queue: .main)
        }
        return URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    func token() async throws -> String {
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.finish(.failure(ServerError(code: 0, message: "Quá thời gian đăng nhập, hãy thử lại."))) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let result { continuation.resume(with: result) }
                else if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiting = continuation }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func stop() {
        timeout?.cancel()
        listener?.cancel()
        listener = nil
    }

    private func finish(_ value: Result<String, Error>) {
        guard result == nil else { return }
        result = value
        waiting?.resume(with: value)
        waiting = nil
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                let all = before + (data ?? Data())
                if all.range(of: Data("\r\n\r\n".utf8)) != nil { return self.answer(connection, String(decoding: all, as: UTF8.self)) }
                if done || error != nil || all.count > 65536 { return connection.cancel() }
                self.read(connection, all)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        let token = Self.token(in: request, path: path)
        let page = "<!doctype html><meta charset=utf-8><title>HA Music</title><style>body{font:17px -apple-system;display:grid;place-items:center;height:90vh;color-scheme:light dark}</style><p>Đã đăng nhập. Bạn có thể đóng trang này và quay lại HA Music."
        let body = token == nil ? "" : page
        let head = "HTTP/1.1 \(token == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in
            connection.cancel()
            // trả trang cho trình duyệt xong mới đóng cổng
            if let token { MainActor.assumeIsolated { self.finish(.success(token)) } }
        })
    }

    nonisolated static func token(in request: String, path: String) -> String? {
        let parts = request.prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let url = URLComponents(string: "http://127.0.0.1\(parts[1])"), url.path == path,
              let code = url.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else { return nil }
        return code
    }
}
