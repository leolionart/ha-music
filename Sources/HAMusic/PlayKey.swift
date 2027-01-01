import AppKit
import ServiceManagement

/// Không app nào giữ phím media thì macOS mở Apple Music, và không có chỗ đổi app mặc định.
/// Một tiến trình ngầm (chính file chạy này với cờ `--play-key`, do launchd giữ) chờ lúc đó: tắt Apple Music rồi mở HA Music.
@MainActor
enum PlayKey {
    static let watchFlag = "--play-key"
    /// Tiến trình ngầm mở app kèm cờ này để app phát luôn.
    static let playFlag = "--play"
    static let request = Notification.Name("studio.naai.nhip.play")
    private nonisolated static let music = "com.apple.Music"

    // MARK: Bật, tắt trong app

    // Không dùng SMAppService.agent: macOS ghim đăng ký theo chữ ký của từng bản, chứng chỉ tự tạo không có Team ID
    // nên cập nhật app xong là tiến trình ngầm bị chặn (OS_REASON_CODESIGNING), đăng ký lại cũng không được.
    private static let label = "\(Bundle.main.bundleIdentifier ?? "studio.naai.nhip.dev").playkey"
    private static let file = URL.libraryDirectory.appending(path: "LaunchAgents/\(label).plist")

    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Trả về false khi người dùng phải tự cho phép trong Cài đặt hệ thống; trang đó đã được mở.
    static func set(_ on: Bool) async throws -> Bool {
        guard on else {
            if isOn { try FileManager.default.removeItem(at: file) }
            await launchctl("bootout", "\(domain)/\(label)")
            return true
        }
        guard let program = Bundle.main.executablePath else { return false }
        let job: [String: Any] = [
            "Label": label, "ProgramArguments": [program, watchFlag], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua",
            // xoá app rồi thì launchd thôi gọi
            "KeepAlive": ["PathState": [program: true]],
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: file, options: .atomic)
        Saved.playKeyVersion = version
        await launchctl("bootout", "\(domain)/\(label)")
        // bản cũ cần chút thời gian để dừng hẳn, trong lúc đó launchd từ chối nạp bản mới
        for _ in 0..<15 {
            if await launchctl("bootstrap", domain, file.path) { return true }
            try? await Task.sleep(for: .milliseconds(300))
        }
        SMAppService.openSystemSettingsLoginItems()
        return false
    }

    /// Tiến trình ngầm vẫn chạy mã của bản cũ sau khi cập nhật, nên nạp lại.
    static func refreshAfterUpdate() {
        guard isOn, Saved.playKeyVersion != version else { return }
        Task { _ = try? await set(true) }
    }

    private static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    private static var domain: String { "gui/\(getuid())" }

    @discardableResult
    private static func launchctl(_ arguments: String...) async -> Bool {
        await withCheckedContinuation { done in
            let tool = Process()
            tool.executableURL = URL(filePath: "/bin/launchctl")
            tool.arguments = arguments
            tool.standardError = FileHandle.nullDevice
            tool.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do { try tool.run() } catch { done.resume(returning: false) }
        }
    }

    // MARK: Tiến trình ngầm

    /// Không tạo `NSApplication`, nếu không macOS coi tiến trình này là HA Music đang mở và không mở app thật nữa.
    static func watch() -> Never {
        var blockedAt = Date.distantPast
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == music else { return }
            MainActor.assumeIsolated {
                // mở từ Dock hay Spotlight có thể trông giống hệt phím Play: mở lại lần nữa thì cho qua
                guard Date.now.timeIntervalSince(blockedAt) > 15, !openedByApp(app.processIdentifier) else { return }
                blockedAt = .now
                app.forceTerminate()
                play()
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    /// App do người dùng mở từ app khác có ghi app cha; app do phím media mở thì không.
    private static func openedByApp(_ pid: pid_t) -> Bool {
        let tool = Process(), output = Pipe()
        tool.executableURL = URL(filePath: "/usr/bin/lsappinfo")
        tool.arguments = ["info", "-only", "parentasn", String(pid)]
        tool.standardOutput = output
        guard (try? tool.run()) != nil, let data = try? output.fileHandleForReading.readToEnd() else { return false }
        return String(decoding: data, as: UTF8.self).contains("parentASN=\"")
    }

    private static func play() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
            return DistributedNotificationCenter.default().postNotificationName(request, object: nil, deliverImmediately: true)
        }
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = [playFlag]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { _, _ in }
    }
}
