import Foundation
import Network

public struct FoundServer: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case musicAssistant, homeAssistant }
    public let kind: Kind
    public let name: String
    public let url: URL
    public var id: String { url.absoluteString }
}

/// Quét Bonjour trong mạng nhà. Music Assistant và Home Assistant đều tự quảng bá địa chỉ qua TXT.
@MainActor
public final class Discovery {
    public var onChange: (([FoundServer]) -> Void)?
    private var browsers: [NWBrowser] = []
    private var found: [FoundServer.Kind: [FoundServer]] = [:]
    private var probed: Set<String> = []
    private var stopped = false

    public init() {}

    public func start() {
        for (kind, type) in [(FoundServer.Kind.musicAssistant, "_mass._tcp"), (.homeAssistant, "_home-assistant._tcp")] {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let servers = results.compactMap { result -> FoundServer? in
                    guard case .bonjour(let txt) = result.metadata, case .service(let name, _, _, _) = result.endpoint else { return nil }
                    return Self.server(kind, service: name, txt: txt.dictionary)
                }
                MainActor.assumeIsolated { self?.update(kind, servers) }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    public func stop() {
        stopped = true
        browsers.forEach { $0.cancel() }
        browsers = []
    }

    nonisolated static func server(_ kind: FoundServer.Kind, service: String, txt: [String: String]) -> FoundServer? {
        let keys = kind == .homeAssistant ? ["internal_url", "base_url", "external_url"] : ["internal_url", "base_url"]
        guard let address = keys.lazy.compactMap({ txt[$0] }).compactMap(ServerAddress.init).first else { return nil }
        let name = kind == .homeAssistant ? txt["location_name"] ?? service : "Music Assistant"
        return FoundServer(kind: kind, name: name, url: address.base)
    }

    private func update(_ kind: FoundServer.Kind, _ servers: [FoundServer]) {
        guard !stopped else { return }
        found[kind] = Dictionary(grouping: servers, by: \.id).compactMap(\.value.first).sorted { $0.id < $1.id }
        publish()
        if kind == .homeAssistant { servers.forEach(probe) }
    }

    private func publish() { onChange?((found[.musicAssistant] ?? []) + (found[.homeAssistant] ?? [])) }

    /// Có Home Assistant mà chưa thấy Music Assistant: thử cổng mặc định của add-on trên cùng máy.
    private func probe(_ home: FoundServer) {
        guard let host = home.url.host(), probed.insert(host).inserted, let url = URL(string: "http://\(host):8095") else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard !stopped, found[.musicAssistant]?.isEmpty != false, await SignIn.isMusicAssistant(url), !stopped else { return }
            found[.musicAssistant] = [FoundServer(kind: .musicAssistant, name: "Music Assistant", url: url)]
            publish()
        }
    }
}
