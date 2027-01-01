import AppKit
import HAMusicCore
import SwiftUI

/// Bản thử không bao giờ nhận bàn phím, để không cướp phím của người đang làm việc trên máy.
final class MainWindow: NSWindow {
    var isPreview = false
    override var canBecomeKey: Bool { !isPreview }
    override var canBecomeMain: Bool { !isPreview }
    // chỉ để vẽ như cửa sổ đang dùng khi chụp thử
    override var isKeyWindow: Bool { isPreview || super.isKeyWindow }
    override var isMainWindow: Bool { isPreview || super.isMainWindow }

    /// Ô nhập nằm trong List bị macOS tự bật nền trắng khi bấm vào, đè lên nền của app.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        defer { clearEditor(); DispatchQueue.main.async { [weak self] in self?.clearEditor() } }
        return super.makeFirstResponder(responder)
    }

    /// Mini player không có thanh tiêu đề nên cách đóng mặc định chỉ kêu bíp.
    override func performClose(_ sender: Any?) {
        if styleMask.contains(.titled) { super.performClose(sender) } else { close() }
    }

    private func clearEditor() {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return }
        editor.drawsBackground = false
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, NSMenuItemValidation {
    let store = Store()
    private var window: MainWindow?
    private(set) var mini: MainWindow?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var keys: Any?
    private var mediaKeys: MediaKeys?

    func applicationDidBecomeActive(_ notification: Notification) { store.scanIfStale() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Preview.isRequested {
            NSApp.setActivationPolicy(.accessory)
            buildMenu()
            observeStatusItem()
            Preview.run(store, statusButton: { self.statusItem?.button }) { self.openWindow(preview: true); return self.window! }
            return
        }
        #endif
        NSApp.setActivationPolicy(.regular)
        buildMenu()
        store.start()
        store.watchUpdates()
        store.openMini = { [weak self] in self?.showMini() }
        openWindow()
        NSApp.activate()
        observeStatusItem()
        mediaKeys = MediaKeys(store)
        PlayKey.refreshAfterUpdate()
        if CommandLine.arguments.contains(PlayKey.playFlag) { store.playFromIdle() }
        DistributedNotificationCenter.default().addObserver(forName: PlayKey.request, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.playFromIdle() }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            let focus = event.type == .keyDown && (event.keyCode == 48 || self?.store.keyboardFocus == true)
            if self?.store.keyboardFocus != focus { self?.store.keyboardFocus = focus }
            guard event.type == .keyDown else { return event }
            // phím cách để phát/tạm dừng, trừ khi đang gõ chữ
            guard let self, event.keyCode == 49, event.window === self.window || event.window === self.mini,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !(event.window?.firstResponder is NSText), self.store.phase == .ready else { return event }
            self.store.playPause()
            return nil
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.reconnectNow() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !store.theme.showMenuBarIcon }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // rời server cho gọn, nhưng không để mạng treo giữ app lại
        Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.store.local.stop() }
                group.addTask { try? await Task.sleep(for: .seconds(1)) }
                await group.next()
                group.cancelAll()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    // MARK: Cửa sổ

    func openWindow(preview: Bool = false) {
        if window == nil {
            let window = MainWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.isPreview = preview
            window.title = "HA Music"
            window.titleVisibility = .hidden
            // toolbar rỗng chỉ để ba nút cửa sổ nằm ngang hàng với header của app
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.delegate = self
            let host = NSHostingController(rootView: RootView().environment(store))
            // SwiftUI ghi đè window.minSize nên cỡ tối thiểu khai báo trong RootView
            host.sizingOptions = .minSize
            window.contentViewController = host
            window.setContentSize(NSSize(width: 1180, height: 760))
            window.center()
            if !preview { window.setFrameAutosaveName("main") }
            self.window = window
        }
        if preview { window?.orderFrontRegardless() } else { window?.makeKeyAndOrderFront(nil) }
        // mở cửa sổ chính trước rồi mới đóng mini: app có thể thoát khi cửa sổ cuối cùng đóng
        mini?.close()
    }

    /// Thu cửa sổ chính thành mini player nổi trên mọi cửa sổ khác.
    @objc func showMini() {
        if mini == nil {
            let mini = MainWindow(contentRect: NSRect(x: 0, y: 0, width: CoverPlayer.size, height: CoverPlayer.size), styleMask: [.borderless, .closable], backing: .buffered, defer: false)
            mini.isPreview = window?.isPreview ?? false
            mini.title = "HA Music mini"
            mini.isOpaque = false
            mini.backgroundColor = .clear
            mini.hasShadow = true
            mini.level = .floating
            mini.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            mini.isReleasedWhenClosed = false
            mini.delegate = self
            let host = NSHostingController(rootView: CoverPlayer(close: { [weak self] in self?.mini?.close() }) { [weak self] in
                self?.openWindow()
            }.environment(store))
            host.sizingOptions = .preferredContentSize
            mini.contentViewController = host
            mini.setContentSize(NSSize(width: CoverPlayer.size, height: CoverPlayer.size))
            // lần đầu nằm ở góc trên phải cửa sổ chính, sau đó nhớ chỗ người dùng đặt
            if mini.isPreview || !mini.setFrameUsingName("mini"), let frame = window?.frame {
                mini.setFrameTopLeftPoint(NSPoint(x: frame.maxX - mini.frame.width, y: frame.maxY))
            }
            // chỗ đã lưu có thể kèm cỡ của bản cũ
            mini.setContentSize(NSSize(width: CoverPlayer.size, height: CoverPlayer.size))
            if !mini.isPreview { mini.setFrameAutosaveName("mini") }
            self.mini = mini
        }
        if mini?.isPreview == true { mini?.orderFrontRegardless() } else { mini?.makeKeyAndOrderFront(nil) }
        window?.close()
    }

    /// Đóng cửa sổ thì bỏ luôn cây giao diện và ảnh, app chỉ còn icon trên menu bar.
    func windowWillClose(_ notification: Notification) {
        if let mini, notification.object as? NSWindow === mini {
            mini.contentViewController = nil
            self.mini = nil
            return
        }
        window?.contentViewController = nil
        window = nil
        ArtworkLoader.shared.clear()
    }

    // MARK: Menu bar

    private func observeStatusItem() {
        withObservationTracking {
            updateStatusItem(visible: store.theme.showMenuBarIcon, playing: store.isPlaying)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatusItem() }
        }
    }

    private func updateStatusItem(visible: Bool, playing: Bool) {
        guard visible else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        item.button?.image = NSImage(systemSymbolName: playing ? "waveform" : "music.note", accessibilityDescription: "HA Music")
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
    }

    @objc private func togglePopover() {
        if let popover { return popover.performClose(nil) }
        guard let button = statusItem?.button else { return }
        let popover = Self.miniPlayer(store) { [weak self] in
            self?.popover?.performClose(nil)
            self?.openWindow()
            NSApp.activate()
        }
        popover.behavior = .transient
        popover.delegate = self
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    static func miniPlayer(_ store: Store, openApp: @escaping () -> Void) -> NSPopover {
        let popover = NSPopover()
        // nền phủ kín cả mũi tên, không lộ dải nền hệ thống ở mép
        popover.hasFullSizeContent = true
        let host = NSHostingController(rootView: MiniPlayer(openApp: openApp).environment(store))
        // phải biết kích thước trước khi mở: popover đổi cỡ sau khi hiện sẽ lệch khỏi icon
        // cộng 13pt mỗi phía cho mũi tên, vì hasFullSizeContent tính cả phần đó
        let fit = host.sizeThatFits(in: NSSize(width: 330, height: 1000))
        let size = NSSize(width: fit.width + 26, height: fit.height + 26)
        host.sizingOptions = []
        host.preferredContentSize = size
        popover.contentViewController = host
        popover.contentSize = size
        return popover
    }

    func popoverDidClose(_ notification: Notification) { popover = nil }

    // MARK: Menu

    private func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let menu = NSMenu(title: title)
            menu.items = items
            holder.submenu = menu
            main.addItem(holder)
        }
        func own(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            return item
        }
        func std(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            return item
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(code)!) }

        add("HA Music", [
            own("Kiểm tra bản mới…", #selector(checkUpdate)),
            .separator(),
            own("Phím Play mở HA Music", #selector(togglePlayKey)),
            own("Ổ nhạc trên mạng…", #selector(musicFolders)),
            own("Sửa giao diện (theme.json)…", #selector(editTheme), ","),
            own("Nạp lại giao diện", #selector(reloadTheme), "r"),
            .separator(),
            own("Đăng xuất", #selector(signOut)),
            .separator(),
            std("Ẩn HA Music", #selector(NSApplication.hide(_:)), "h"),
            std("Thoát", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Sửa", [
            std("Hoàn tác", Selector(("undo:")), "z"),
            .separator(),
            std("Cắt", #selector(NSText.cut(_:)), "x"),
            std("Chép", #selector(NSText.copy(_:)), "c"),
            std("Dán", #selector(NSText.paste(_:)), "v"),
            std("Chọn tất cả", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Phát nhạc", [
            own("Phát / Tạm dừng", #selector(playPause), "p"),
            own("Bài kế", #selector(nextTrack), arrow(NSRightArrowFunctionKey)),
            own("Bài trước", #selector(previousTrack), arrow(NSLeftArrowFunctionKey)),
            .separator(),
            own("Tăng âm lượng", #selector(volumeUp), arrow(NSUpArrowFunctionKey)),
            own("Giảm âm lượng", #selector(volumeDown), arrow(NSDownArrowFunctionKey)),
            .separator(),
            own("Thích / Bỏ thích bài đang phát", #selector(like), "l"),
            own("Radio theo bài đang phát", #selector(radio), "r", [.command, .shift]),
            own("Mở bài đang phát trên YouTube", #selector(openOnYouTube), "y", [.command, .shift]),
            .separator(),
            own("Playlist mới…", #selector(newPlaylist), "n", [.command, .shift]),
        ])
        add("Xem", [
            own("Quay lại", #selector(goBack), "["),
            own("Tìm kiếm", #selector(search), "f"),
            own("Hàng đợi", #selector(toggleQueue), "u"),
            own("Đang phát", #selector(toggleNowPlaying), "n"),
        ])
        add("Cửa sổ", [
            own("Mở cửa sổ chính", #selector(showMain), "0"),
            own("Chuyển sang mini player", #selector(showMini), "m", [.command, .shift]),
            std("Đóng", #selector(NSWindow.performClose(_:)), "w"),
            std("Thu nhỏ", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        NSApp.mainMenu = main
    }

    @objc private func checkUpdate() { openWindow(); Task { await store.checkUpdate(quiet: false) } }
    @objc private func togglePlayKey() {
        let on = !PlayKey.isOn
        Task {
            do {
                let done = try await PlayKey.set(on)
                if on { store.show(done ? "Bấm phím Play lúc chưa phát gì sẽ mở HA Music, kể cả khi app đã thoát." : "Cho phép HA Music chạy nền trong Cài đặt hệ thống để dùng phím Play.", seconds: 8) }
            } catch { store.show(error.localizedDescription) }
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(togglePlayKey) { item.state = PlayKey.isOn ? .on : .off }
        return true
    }

    @objc private func editTheme() { store.editTheme() }
    @objc private func reloadTheme() { store.reloadTheme() }
    @objc private func signOut() { store.signOut() }
    @objc private func playPause() { store.playPause() }
    @objc private func nextTrack() { store.next() }
    @objc private func previousTrack() { store.previous() }
    @objc private func volumeUp() { store.setVolume((store.player?.volume ?? 0) + 5) }
    @objc private func volumeDown() { store.setVolume((store.player?.volume ?? 0) - 5) }
    @objc private func like() { store.toggleLikeCurrent() }
    @objc private func radio() { if let media = store.current?.media, media.kind == .track { store.startRadio(media) } }
    @objc private func openOnYouTube() { if let media = store.current?.media, media.kind == .track { store.openOnYouTube(media) } }
    @objc private func musicFolders() { if store.phase == .ready { openWindow(); store.dialog = .folders } }
    @objc private func newPlaylist() { if store.phase == .ready { openWindow(); store.dialog = .create(adding: []) } }
    @objc private func goBack() { store.back() }
    @objc private func search() { openWindow(); store.showNowPlaying = false; store.focusSearch += 1 }
    @objc private func toggleQueue() { store.showQueue.toggle() }
    @objc private func toggleNowPlaying() { store.showNowPlaying = store.current != nil && !store.showNowPlaying }
    @objc private func showMain() { openWindow() }
}
