import AppKit

// bản cũ gọi khi cập nhật: chỉ lưu token rồi thoát, không mở giao diện
if CommandLine.arguments.dropFirst().first == Credentials.adoptFlag { exit(Credentials.adopt() ? 0 : 1) }

MainActor.assumeIsolated {
    if CommandLine.arguments.dropFirst().first == PlayKey.watchFlag { PlayKey.watch() }
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
