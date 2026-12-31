import AppKit
import NhipCore
import SwiftUI

// Cập nhật trong app từ GitHub Releases.

extension Store {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Hỏi lúc mở app rồi mỗi ngày một lần. Lỗi mạng khi tự hỏi thì im lặng.
    func watchUpdates() {
        Task {
            while !Task.isCancelled {
                await checkUpdate(quiet: true)
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    func checkUpdate(quiet: Bool) async {
        guard !updating else { return }
        do {
            let release = try await Updater.check()
            update = release.flatMap { Updater.isNewer($0.version, than: Self.version) ? $0 : nil }
            guard !quiet else { return }
            if let update { dialog = .update(update) } else { show("Đang dùng bản mới nhất (\(Self.version)).") }
        } catch {
            if !quiet { show(error.localizedDescription) }
        }
    }

    func install(_ release: Release) {
        guard !updating else { return }
        updating = true
        show("Đang tải HA Music \(release.version)…", seconds: 120)
        Task {
            do {
                let bundle = Bundle.main.bundleURL
                try await Updater.install(release, over: bundle)
                try Updater.reopen(bundle, after: ProcessInfo.processInfo.processIdentifier)
                NSApp.terminate(nil)
            } catch {
                updating = false
                show(error.localizedDescription, seconds: 8)
            }
        }
    }
}

/// Nút ở cuối thanh bên, chỉ hiện khi có bản mới.
struct UpdateButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let update = store.update {
            Button { store.dialog = .update(update) } label: {
                Label(store.updating ? "Đang cập nhật…" : "Có bản \(update.version)", systemImage: "arrow.down.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill).disabled(store.updating).padding(12)
        }
    }
}
