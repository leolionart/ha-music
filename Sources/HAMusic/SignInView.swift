import AppKit
import HAMusicCore
import SwiftUI

@MainActor @Observable
final class SignInModel {
    enum Method: Hashable { case homeAssistant, account, token }

    private(set) var servers: [FoundServer] = []
    private(set) var scanning = true
    var server = Saved.server ?? "" { didSet { if server != oldValue { checkProviders() } } }
    /// nil thì ưu tiên Home Assistant, server không có mới dùng tài khoản.
    var chosen: Method?
    var method: Method { chosen ?? (hasHomeAssistant == false ? .account : .homeAssistant) }
    /// nil khi chưa biết.
    private(set) var hasHomeAssistant: Bool?
    var username = ""
    var password = ""
    var token = ""
    private(set) var busy = false
    var error: String?

    @ObservationIgnored private var picked = ""
    @ObservationIgnored private var discovery: Discovery?
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?

    var music: [FoundServer] { servers.filter { $0.kind == .musicAssistant } }
    var homes: [FoundServer] { servers.filter { $0.kind == .homeAssistant } }

    var ready: Bool {
        guard ServerAddress(server) != nil else { return false }
        return switch method {
        case .homeAssistant: hasHomeAssistant != false
        case .account: !username.isEmpty && !password.isEmpty
        case .token: !token.isEmpty
        }
    }

    func scan() {
        discovery?.stop()
        servers = []
        scanning = true
        let discovery = Discovery()
        self.discovery = discovery
        discovery.onChange = { [weak self] list in
            guard let self else { return }
            servers = list
            // chưa ai sửa ô địa chỉ thì chọn giúp, ưu tiên server chạy cùng máy với Home Assistant
            if server.isEmpty || server == picked {
                let hosts = Set(homes.compactMap { $0.url.host() })
                if let best = music.first(where: { hosts.contains($0.url.host() ?? "") }) ?? music.first {
                    picked = best.url.absoluteString
                    if server != picked { server = picked }
                }
            }
        }
        discovery.start()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.discovery === discovery { self?.scanning = false }
        }
        if !server.isEmpty { checkProviders() }
    }

    func pick(_ found: FoundServer) { picked = ""; server = found.url.absoluteString }

    func stop() { discovery?.stop(); discovery = nil; check?.cancel(); cancel() }

    private func checkProviders() {
        check?.cancel()
        hasHomeAssistant = nil
        guard let address = ServerAddress(server) else { return }
        check = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let supported = try? await SignIn.supportsHomeAssistant(address), !Task.isCancelled else { return }
            hasHomeAssistant = supported
        }
    }

    func submit(_ store: Store) {
        guard let address = ServerAddress(server), !busy else { return }
        busy = true
        error = nil
        work = Task {
            do {
                var token: String? = method == .token ? token.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                if method == .homeAssistant {
                    token = try await SignIn.withHomeAssistant(address) { NSWorkspace.shared.open($0) }
                    NSApp.activate()
                }
                try await store.signIn(address: address, token: token, username: username, password: password)
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            password = ""
            busy = false
        }
    }

    func cancel() { work?.cancel() }
}

struct SignInView: View {
    @Environment(Store.self) private var store
    @State private var model = SignInModel()

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92)
                Text("HA Music").font(.largeTitle.bold())
                Text("Kết nối với Music Assistant của bạn").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                servers
                Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5)
                credentials
                if let error = model.error ?? store.message {
                    Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                submit
            }
            .controlSize(.large)
            .padding(20).frame(width: 380)
            .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Backdrop()
                // chưa có bìa nào nên dùng màu xanh mặc định
                RadialGradient(colors: [Color(red: 0.12, green: 0.56, blue: 1).opacity(0.55), .clear], center: .topLeading, startRadius: 0, endRadius: 760)
                RadialGradient(colors: [Color(red: 0.1, green: 0.78, blue: 0.86).opacity(0.42), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 820)
            }
            .ignoresSafeArea()
        }
        .onAppear { model.scan() }
        .onDisappear { model.stop() }
    }

    private var servers: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Trong mạng nhà").font(.headline)
                Spacer()
                if model.scanning, model.music.isEmpty { Spinner() }
                else { Button("Quét lại", systemImage: "arrow.clockwise") { model.scan() }.labelStyle(.iconOnly).buttonStyle(.plain).help("Quét lại") }
            }
            ForEach(model.music) { found in
                let chosen = model.server == found.url.absoluteString
                Button { model.pick(found) } label: {
                    row("music.note.house.fill", found.name, found.url, trailing: chosen ? "checkmark.circle.fill" : "circle", active: chosen)
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            }
            ForEach(model.homes) { row("house.fill", "Home Assistant · \($0.name)", $0.url, trailing: nil, active: false) }
            if model.music.isEmpty, !model.scanning {
                Text("Không thấy Music Assistant. Kiểm tra quyền Mạng cục bộ của HA Music trong Cài đặt hệ thống, hoặc nhập địa chỉ bên dưới.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Địa chỉ Music Assistant", text: $model.server, prompt: Text("music.example.org")).inputBox()
        }
    }

    private func row(_ symbol: String, _ name: String, _ url: URL, trailing: String?, active: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).frame(width: 26).foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium).lineLimit(1)
                Text(url.host().map { h in url.port.map { "\(h):\($0)" } ?? h } ?? "").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let trailing { Image(systemName: trailing).foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.primary.opacity(active ? 0.09 : 0.04), in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect)
    }

    @ViewBuilder private var credentials: some View {
        switch model.method {
        case .homeAssistant:
            Text(model.hasHomeAssistant == false
                 ? "Server này chưa bật đăng nhập bằng Home Assistant."
                 : "Trình duyệt sẽ mở trang Home Assistant. Đăng nhập xong thì quay lại HA Music.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .account:
            TextField("Tên đăng nhập Music Assistant", text: $model.username).inputBox()
            SecureField("Mật khẩu", text: $model.password).inputBox()
        case .token:
            SecureField("Access token", text: $model.token).inputBox()
            Text("Tạo trên web Music Assistant: Profile → Access Tokens.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var submit: some View {
        VStack(spacing: 10) {
            if model.busy, model.method == .homeAssistant {
                HStack {
                    Spinner()
                    Text("Đang chờ trình duyệt…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Huỷ") { model.cancel() }.buttonStyle(.pill)
                }
            } else {
                Button { model.submit(store) } label: {
                    Label(model.method == .homeAssistant ? "Đăng nhập bằng Home Assistant" : model.busy ? "Đang kết nối…" : "Kết nối",
                          systemImage: model.method == .homeAssistant ? "house.fill" : "arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillStyle(prominent: true, height: 40)).disabled(!model.ready || model.busy).keyboardShortcut(.defaultAction)
            }
            MenuButton {
                @MainActor func way(_ title: String, _ symbol: String, _ method: SignInModel.Method) -> MenuEntry {
                    .action(title, symbol, checked: model.method == method) { model.chosen = method }
                }
                return [way("Home Assistant", "house", .homeAssistant), way("Tài khoản Music Assistant", "person", .account), way("Access token", "key", .token)]
            } label: { Text("Cách đăng nhập khác").contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(.secondary).disabled(model.busy)
        }
        .frame(maxWidth: .infinity)
    }
}
