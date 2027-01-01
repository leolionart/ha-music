import AppKit
import HAMusicCore
import SwiftUI

// Cập nhật trong app từ GitHub Releases.

enum UpdateStep: Equatable {
    case downloading(Double), installing, reopening

    var label: String {
        switch self {
        case .downloading(let part): "Đang tải \(Int(part * 100))%"
        case .installing: "Đang cài…"
        case .reopening: "Đang mở lại…"
        }
    }

    var part: Double { if case .downloading(let part) = self { part } else { 1 } }
}

extension NSApplication {
    /// Thoát từ một `Task`. Gọi thẳng `terminate` ở đó thì app treo: nó chờ `applicationShouldTerminate`,
    /// còn việc dọn dẹp bên trong lại chờ chính `Task` này trả luồng chính.
    func quitFromTask() {
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }
}

extension Store {
    var updating: Bool { updateStep != nil }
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
        updateStep = .downloading(0)
        Task {
            do {
                let bundle = Bundle.main.bundleURL
                try await Updater.install(release, over: bundle) { part in
                    Task { @MainActor in if self.updating { self.updateStep = part < 1 ? .downloading(part) : .installing } }
                }
                updateStep = .reopening
                await handOverToken(to: bundle)
                try Updater.reopen(bundle, after: ProcessInfo.processInfo.processIdentifier)
                NSApp.quitFromTask()
            } catch {
                updateStep = nil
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
                Label(store.updateStep?.label ?? "Có bản \(update.version)", systemImage: "arrow.down.circle.fill").monospacedDigit().frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill).allowsHitTesting(!store.updating)
            .overlay(alignment: .bottomLeading) {
                if let step = store.updateStep {
                    GeometryReader { area in Capsule().fill(.tint).frame(width: area.size.width * step.part) }
                        .frame(height: 3).padding(.horizontal, 16).padding(.bottom, 4).animation(.linear(duration: 0.2), value: step.part)
                }
            }
            .padding(12)
        }
    }
}
