#if DEBUG
import AppKit
import HAMusicCore
import SwiftUI

/// Chế độ thử: chạy với server thử, tự chụp cửa sổ ra PNG rồi thoát. HAMUSIC_HOLD=<giây> giữ app lại để đo RAM. Không có trong bản release.
/// HAMUSIC_PREVIEW=<thư mục ảnh> HAMUSIC_SERVER=<địa chỉ> HAMUSIC_TOKEN=<token của server thử>
@MainActor
enum Preview {
    private static let env = ProcessInfo.processInfo.environment
    @Observable final class Flags { var editing = false; var erased = false }
    private static let flags = Flags()
    /// Bật chế độ sửa playlist và thẻ Cùng style để chụp.
    static var editing: Bool { get { flags.editing } set { flags.editing = newValue } }
    static var erased: Bool { get { flags.erased } set { flags.erased = newValue } }
    /// Trang web app định mở; chế độ thử không mở trình duyệt thật.
    static var opened: URL?
    static var isRequested: Bool { env["HAMUSIC_PREVIEW"] != nil }
    /// HAMUSIC_TAKE=1: nhận phím dù app khác đang ra tiếng, để thử được lúc máy đang phát nhạc.
    static var ignoresOthers: Bool { env["HAMUSIC_TAKE"] != nil }
    static var usesLocal: Bool { env["HAMUSIC_LOCAL"] != nil || env["HAMUSIC_MEDIA"] != nil }

    static func run(_ store: Store, statusButton: @escaping () -> NSView?, _ open: @escaping () -> NSWindow) {
        Task {
            do {
                let account = "preview-\(getpid()).invalid"
                try Credentials.save("thử", for: account)
                guard Credentials.token(for: account) == "thử" else { throw CocoaError(.featureUnsupported) }
                Credentials.remove(for: account)
                let folder = URL(filePath: env["HAMUSIC_PREVIEW"]!)
                if env["HAMUSIC_DARK"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
                let window = open()
                if let path = env["HAMUSIC_INSTALL"] { return try await installFlow(store, URL(filePath: path)) }
                if env["HAMUSIC_SAMPLE"] != nil { try await Task.sleep(for: .seconds(1)); return try await sample(store, window, folder, statusButton()) }
                try await shot(window, folder, "0-dang-nhap")
                guard let address = ServerAddress(env["HAMUSIC_SERVER"] ?? ""), let token = env["HAMUSIC_TOKEN"] else { exit(2) }
                try await store.signIn(address: address, token: token, username: "", password: "", remember: false)
                if env["HAMUSIC_SWITCH"] != nil { try await switchMini(store, window, folder); exit(0) }
                if env["HAMUSIC_LOCAL"] != nil { try await local(store, window, folder); exit(0) }
                if env["HAMUSIC_FIELDS"] != nil { try await fields(store, window, folder); exit(0) }
                if env["HAMUSIC_KNOB"] != nil { try await knob(store, window, folder); exit(0) }
                if env["HAMUSIC_MOTION"] != nil { try await motion(store, window, folder); exit(0) }
                if env["HAMUSIC_MEDIA"] != nil { try await media(store); exit(0) }
                if env["HAMUSIC_SCAN"] != nil { try await scan(store, window, folder); exit(0) }
                if env["HAMUSIC_TUBE"] != nil {
                    for (index, query) in env["HAMUSIC_TUBE"]!.split(separator: "|").enumerated() {
                        store.query = String(query)
                        store.go(.search)
                        try await Task.sleep(for: .seconds(6))
                        try await shot(window, folder, "60-youtube-\(index)")
                        // thử nút "Tìm trên YouTube" ở góc phải tiêu đề đầu tiên
                        let size = window.contentView!.bounds.size
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] where query.hasPrefix("track") {
                            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: size.width - 100, y: size.height - 90), modifierFlags: [],
                                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                        }
                        if query.hasPrefix("track") { try await Task.sleep(for: .seconds(4)); try await shot(window, folder, "61-da-bam-\(index)") }
                    }
                    exit(0)
                }
                if env["HAMUSIC_RADIO"] != nil { try await radio(store, window, folder); exit(0) }
                if env["HAMUSIC_ERASE"] != nil { try await erase(store, window, folder); exit(0) }
                if let path = env["HAMUSIC_FOLDER"] { try await folders(store, window, folder, URL(filePath: path)); exit(0) }
                if env["HAMUSIC_STYLE"] != nil { try await style(store, window, folder); exit(0) }
                if env["HAMUSIC_README"] != nil { return try await readme(store, window, folder) }
                try await shot(window, folder, "1-yeu-thich")
                store.go(.library(.track))
                try await shot(window, folder, "2-bai-hat")
                store.go(.library(.playlist))
                try await shot(window, folder, "9-playlist-tat-ca")
                store.go(.library(.album))
                try await shot(window, folder, "3-album")
                if let playlist = store.playlists.first(where: { $0.isEditable == true }) ?? store.playlists.first {
                    store.go(.collection(playlist))
                    store.showQueue = true
                    try await shot(window, folder, "4-playlist")
                    if let seed = try await store.client?.library(.track).first(where: { $0.aliases.contains { $0.hasPrefix("test") } }) {
                        store.play([seed])
                        try await Task.sleep(for: .seconds(2))
                        Preview.editing = true
                        try await shot(window, folder, "10-sua-playlist")
                        Preview.editing = false
                        store.dialog = .create(adding: [seed])
                        try await shot(window, folder, "11-playlist-moi")
                        store.dialog = nil
                        try await playlistFlow(store, seed)
                        try await input(store, window, folder)
                        store.go(.similar(seed))
                        try await shot(window, folder, "12-cung-style")
                        store.go(.collection(playlist))
                    }
                    // macOS hay tự vẽ vạch dưới header khi nội dung cuộn
                    window.setContentSize(NSSize(width: 1000, height: 560))
                    Preview.editing = true
                    try await shot(window, folder, "16-nho-nhat")
                    Preview.editing = false
                    store.go(.favorites(.track))
                    try await shot(window, folder, "17-nho-yeu-thich")
                    store.go(.collection(playlist))
                    window.setContentSize(NSSize(width: 1180, height: 520))
                    try await Task.sleep(for: .seconds(1))
                    scroll(window.contentView, by: 330)
                    try await shot(window, folder, "8-dang-cuon")
                    window.setContentSize(NSSize(width: 1180, height: 760))
                    store.showNowPlaying = true
                    try await shot(window, folder, "6-dang-phat")
                    store.showNowPlaying = false
                    let mini = AppDelegate.miniPlayer(store) {}
                    mini.behavior = .applicationDefined
                    let anchor = window.contentView!
                    mini.show(relativeTo: NSRect(x: anchor.bounds.midX, y: anchor.bounds.midY, width: 1, height: 1), of: anchor, preferredEdge: .minY)
                    if let shown = mini.contentViewController?.view.window { try await shot(shown, folder, "7-menu-bar") }
                    mini.close()
                }
                store.query = env["HAMUSIC_QUERY"] ?? "track"
                store.go(.search)
                store.showQueue = false
                try await shot(window, folder, "5-tim-kiem")
                if let hold = env["HAMUSIC_HOLD"].flatMap(Double.init) {
                    print("MỞ"); fflush(stdout)
                    try await Task.sleep(for: .seconds(hold))
                    window.close()
                    print("ĐÓNG"); fflush(stdout)
                    try await Task.sleep(for: .seconds(hold))
                }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("preview: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// HAMUSIC_SAMPLE=1 HAMUSIC_SIDEBAR=1: bấm nút ẩn rồi hiện thanh bên, chụp viền focus lúc mở app và khi dùng Tab.
    private static func sidebar(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        let height = window.contentView!.bounds.size.height
        func click(_ x: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - 29), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
            try await Task.sleep(for: .seconds(1))
        }
        UserDefaults.standard.removeObject(forKey: "sidebar.shown")
        try await Task.sleep(for: .milliseconds(500))
        func shown() -> Bool { UserDefaults.standard.object(forKey: "sidebar.shown") as? Bool ?? true }
        window.selectNextKeyView(nil)
        try await shot(window, folder, "24-mo-app")
        store.keyboardFocus = true
        try await shot(window, folder, "25-dung-tab")
        store.keyboardFocus = false
        try await click(store.theme.sidebarWidth - 29)
        print(shown() ? "HỎNG:" : "đạt:", "nút ẩn thanh bên")
        try await shot(window, folder, "26-an")
        try await click(101)
        print(shown() ? "đạt:" : "HỎNG:", "nút hiện thanh bên")
    }

    /// HAMUSIC_SWITCH=1: bấm nút chuyển sang mini player rồi quay lại cửa sổ chính.
    private static func switchMini(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        guard let app = NSApp.delegate as? AppDelegate else { return print("HỎNG: không có AppDelegate") }
        store.openMini = { app.showMini() }
        func click(_ window: NSWindow, _ x: CGFloat, _ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
            try await Task.sleep(for: .seconds(1))
        }
        func check(_ ok: Bool, _ what: String) { print(ok ? "đạt:" : "HỎNG:", what) }
        for _ in 0..<40 where store.localPlayer?.available != true { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(500))
        if let song = try await store.client?.library(.track).first(where: { $0.name == "Bóng nắng" }) { store.play([song]) }
        try await Task.sleep(for: .seconds(3))
        try await shot(window, folder, "21-nut-mini")
        let size = window.contentView!.bounds.size
        try await click(window, size.width - 33, size.height - 29)
        guard let mini = app.mini else { return print("HỎNG: bấm nút không mở mini player") }
        check(!window.isVisible && mini.isVisible, "nút mở mini và đóng cửa sổ chính")
        check(mini.level == .floating && mini.canBecomeKey == false, "mini nổi trên cùng, bản thử không nhận phím")
        print("cỡ mini:", mini.frame.size)
        try await shot(mini, folder, "22-mini-noi")
        check(store.isPlaying, "vẫn phát khi chuyển sang mini")
        func hover(_ on: Bool) async throws {
            func find(_ view: NSView) -> HoverArea.Area? { view as? HoverArea.Area ?? view.subviews.lazy.compactMap(find).first }
            guard let area = find(mini.contentView!), let event = NSEvent.enterExitEvent(with: on ? .mouseEntered : .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                                                        windowNumber: mini.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
            else { return print("HỎNG: không có vùng bắt chuột") }
            if on { area.mouseEntered(with: event) } else { area.mouseExited(with: event) }
            try await Task.sleep(for: .milliseconds(900))
        }
        print("chuột thật nằm trong mini:", mini.frame.contains(NSEvent.mouseLocation))
        // chưa rê chuột thì chỗ của nút phát không bấm được
        try await click(mini, 150, 184)
        check(store.isPlaying, "nút ẩn không nhận bấm")
        try await hover(true)
        try await shot(mini, folder, "28-mini-re-chuot")
        try await click(mini, 150, 184)
        check(!store.isPlaying, "rê chuột vào thì bấm được nút dừng")
        store.playPause()
        let before = store.palette?.key
        if let other = try await store.client?.library(.track).first(where: { $0.name == "Drill bến cảng" }) { store.play([other]) }
        for _ in 0..<40 where store.palette?.key == before { try await Task.sleep(for: .milliseconds(200)) }
        check(before != nil && store.palette != nil && store.palette?.key != before, "màu mini đổi theo bìa bài mới")
        try await shot(mini, folder, "27-mini-doi-mau")
        try await click(mini, 29, 29)
        try await hover(false)
        try await shot(mini, folder, "23-mini-menu")
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mini.windowNumber,
                                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!, atStart: false)
        try await Task.sleep(for: .milliseconds(500))
        try await shot(mini, folder, "29-mini-roi-chuot")
        try await hover(true)
        try await shot(mini, folder, "31-mini-nut")
        try await hover(false)
        store.clearQueue()
        for _ in 0..<30 where store.current != nil { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(1000))
        check(store.current == nil, "xoá được hàng đợi")
        try await shot(mini, folder, "30-mini-trong")
        try await click(mini, 25, mini.frame.height - 25)
        let main = NSApp.windows.first { $0 is MainWindow && $0.isVisible && $0.styleMask.contains(.titled) }
        check(app.mini == nil && !mini.isVisible && main != nil, "nút trong mini mở lại cửa sổ chính")
        app.showMini()
        try await Task.sleep(for: .milliseconds(500))
        app.mini?.performClose(nil)
        check(app.mini == nil, "⌘W đóng mini")
        store.playPause()
        try await Task.sleep(for: .milliseconds(500))
        await store.local.stop()
    }

    /// HAMUSIC_LOCAL=1: phát trên máy này ở chế độ câm.
    private static func local(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        for _ in 0..<40 where store.localPlayer?.available != true { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(500))
        print(store.player.map(store.isLocal) == true ? "đạt:" : "HỎNG:", "tự chọn máy này", store.player?.name ?? "không có")
        let songs = try await store.client?.library(.track) ?? []
        store.go(.library(.track))
        store.play([songs.first { $0.bestFormat == nil } ?? songs[0]])
        try await Task.sleep(for: .seconds(4))
        print(await store.local.current(), "đang phát:", store.isPlaying)
        store.setVolume(40)
        let size = window.contentView!.bounds.size
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: size.width - 210, y: 49), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        try await shot(window, folder, "20-may-nay")
        print(await store.local.current().volume == 40 ? "đạt:" : "HỎNG:", "âm lượng")
        store.playPause()
        try await Task.sleep(for: .seconds(1))
        print(await store.local.current().rate == nil ? "đạt:" : "HỎNG:", "tạm dừng thì tắt thiết bị âm thanh")
        await store.local.stop()
    }

    /// HAMUSIC_FIELDS=1: bấm vào ô tìm kiếm, không được hiện nền trắng của ô nhập hệ thống.
    private static func fields(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        store.go(.library(.track))
        try await Task.sleep(for: .seconds(1))
        let size = window.contentView!.bounds.size
        // đang trộn bài thì bấm bài nào vẫn phải phát đúng bài đó
        if let player = store.players.first(where: { $0.available && $0.name == "Phòng khách" }) { store.select(player) }
        try await Task.sleep(for: .seconds(1))
        let wasShuffled = store.queue?.shuffle == true
        if !wasShuffled { store.toggleShuffle() }
        try await Task.sleep(for: .seconds(1))
        let songs = try await store.client?.library(.track) ?? []
        for row in [1, 4, 7] where row < songs.count {
            for (type, clicks) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 330, y: size.height - 129 - 52 * CGFloat(row)), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!, atStart: false)
            }
            try await Task.sleep(for: .seconds(1.5))
            let name = store.current?.media?.name ?? "không có"
            print(name == songs[row].name && store.queue?.shuffle == true ? "đạt:" : "HỎNG:", "bấm", songs[row].name, "→ phát", name)
        }
        if !wasShuffled { store.toggleShuffle() }
        for (name, x, y) in [("19-o-tim-kiem", size.width - (store.showQueue ? store.theme.queueWidth + 160 : 160), 29.0)] {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
            try await shot(window, folder, name)
            var painted: [String] = [], view = window.firstResponder as? NSView
            let editing = view is NSTextView
            while let v = view {
                if (v as? NSTextView)?.drawsBackground == true || (v as? NSClipView)?.drawsBackground == true || (v as? NSTextField)?.drawsBackground == true { painted.append("\(type(of: v))") }
                view = v is NSTextField ? nil : v.superview
            }
            print(editing && painted.isEmpty ? "đạt:" : "HỎNG:", "ô nhập không có nền trắng", name, painted)
        }
        window.makeFirstResponder(nil)
    }

    /// HAMUSIC_README=1: chụp ảnh minh hoạ cho README. Chỉ dùng với dữ liệu giả.
    private static func readme(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        let songs = try await store.client?.library(.track) ?? []
        guard let player = store.players.first(where: { $0.available && $0.name == "Phòng khách" }), !songs.isEmpty else { exit(3) }
        store.select(player)
        func song(_ name: String) -> MediaItem { songs.first { $0.name == name } ?? songs[0] }
        store.play([song("Drill bến cảng")] + songs)
        store.showQueue = true
        if let list = store.myPlaylists.first(where: { $0.name == "Lái xe đêm" }) { store.go(.collection(list)) }
        try await Task.sleep(for: .seconds(2))
        try await shot(window, folder, "playlist")
        store.showQueue = false
        store.go(.library(.track))
        try await Task.sleep(for: .seconds(1))
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 520, y: window.contentView!.bounds.height - 180), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        try await shot(window, folder, "menu")
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!, atStart: false)
        try await Task.sleep(for: .milliseconds(400))
        NSApp.appearance = NSAppearance(named: .darkAqua)
        store.play([song("Phố không đèn")] + songs)
        store.showQueue = true
        store.showNowPlaying = true
        try await Task.sleep(for: .seconds(2))
        try await shot(window, folder, "now-playing")
        let mini = AppDelegate.miniPlayer(store) {}
        mini.behavior = .applicationDefined
        let anchor = window.contentView!
        mini.show(relativeTo: NSRect(x: anchor.bounds.midX, y: anchor.bounds.midY, width: 1, height: 1), of: anchor, preferredEdge: .maxY)
        if let shown = mini.contentViewController?.view.window { try await shot(shown, folder, "mini-player") }
        exit(0)
    }

    /// Chuột và phím giả, chỉ đưa vào hàng sự kiện của chính app này, không đụng bàn phím của máy.
    private static func input(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        let size = window.contentView!.bounds.size
        func mouse(_ x: CGFloat, _ y: CGFloat, right: Bool = false) async throws {
            for type in right ? [NSEvent.EventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(600))
        }
        func key(_ code: UInt16) async throws {
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!, atStart: false)
            try await Task.sleep(for: .milliseconds(120))
        }
        func check(_ what: String, _ ok: Bool) { print(ok ? "đạt:" : "HỎNG:", what) }
        store.showQueue = false
        store.go(.library(.track))
        try await Task.sleep(for: .seconds(1.5))
        // mép trên của nút nằm trong vùng tiêu đề cửa sổ, nơi hệ thống có thể chặn chuột
        try await mouse(size.width - 33, 17)
        check("bấm nút trên header", store.showQueue)
        try await mouse(420, 200, right: true)
        try await shot(window, folder, "13-menu-chuot-phai")
        for _ in 0..<7 { try await key(125) }
        try await key(36); try await key(125); try await shot(window, folder, "14-menu-playlist")
        try await key(123); try await key(53)
        try await Task.sleep(for: .milliseconds(400))
        try await mouse(420, 200, right: true)
        for _ in 0..<5 { try await key(125) }
        try await key(36)
        try await Task.sleep(for: .seconds(1))
        if case .similar = store.route { check("chuột phải, phím mũi tên, Return", true) } else { check("chuột phải, phím mũi tên, Return", false) }
        try await fields(store, window, folder)
        store.dialog = .clearQueue
        try await Task.sleep(for: .milliseconds(600))
        try await key(36)
        check("Return không tự xoá", store.dialog != nil && store.current != nil)
        try await shot(window, folder, "15-xac-nhan")
        try await key(53)
        check("Esc đóng hộp thoại", store.dialog == nil)
        store.showQueue = true
    }

    /// Tạo, đổi tên, bỏ bài, xoá playlist qua Store; trang đang mở phải đổi theo.
    private static func playlistFlow(_ store: Store, _ song: MediaItem) async throws {
        func check(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<130 { if ok() { return print("đạt:", what) }; try await Task.sleep(for: .milliseconds(150)) }
            print("HỎNG:", what, store.message ?? "")
        }
        func opened() -> MediaItem? { if case .collection(let item) = store.route { item } else { nil } }
        store.createPlaylist("Thử giao diện", adding: [])
        try await check("tạo xong mở luôn trang") { opened()?.name == "Thử giao diện" && store.myPlaylists.contains { $0.name == "Thử giao diện" } }
        guard let list = opened() else { return }
        store.add([song], to: list)
        try await check("thêm bài") { store.playlistEdits[list.uri] == 1 }
        store.dialog = .rename(list)
        try await shot(NSApp.windows.first { $0 is MainWindow }!, URL(filePath: env["HAMUSIC_PREVIEW"]!), "11-doi-ten")
        store.dialog = nil
        store.rename(list, to: "Thử tên mới")
        try await check("trang đang mở đổi tên") { opened()?.name == "Thử tên mới" }
        store.delete(list)
        try await check("xoá thì rời trang") { opened()?.uri != list.uri && !store.playlists.contains { $0.uri == list.uri } }
    }

    /// HAMUSIC_SAMPLE=1: chụp màn Đang phát với tiêu đề rất dài, không cần server.
    private static func sample(_ store: Store, _ window: NSWindow, _ folder: URL, _ button: NSView?) async throws {
        let long = "TRỐNG VẮNG - ANH TÀI ĐỖ HOÀNG HIỆP | TIẾT MỤC SOLO ANH TRAI VƯỢT NGÀN CHÔNG GAI 2024"
        func item(_ i: Int, _ name: String) -> [String: Any] {
            ["queue_item_id": "\(i)", "name": name, "duration": 170,
             "media_item": ["item_id": "\(i)", "provider": "library", "uri": "library://track/\(i)", "name": name, "media_type": "track",
                            "artists": [["item_id": "1", "provider": "library", "uri": "library://artist/1", "name": "YEAH1 MUSIC", "media_type": "artist"]],
                            "album": ["item_id": "\(i)", "provider": "library", "uri": "library://album/\(i)", "name": name, "media_type": "album"]]]
        }
        func decode<T: Decodable>(_ value: Any, _ type: T.Type) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let items = [item(0, long), item(1, "Bài ngắn"), item(2, long + " (OFFICIAL MUSIC VIDEO)")]
        let player = try decode(["player_id": "p", "display_name": "Loa mẫu", "available": true, "enabled": true, "volume_level": 35], Player.self)
        let queue = try decode(["queue_id": "p", "state": "paused", "current_index": 0, "elapsed_time": 60, "current_item": items[0]], PlayQueue.self)
        store.loadSample(queue, player, try decode(items, [QueueItem].self))
        try await Task.sleep(for: .seconds(1))
        if env["HAMUSIC_UPDATE"] != nil {
            store.update = Release(version: "9.9.9", notes: "- Thêm một tính năng mới.\n- Sửa một lỗi có phần mô tả dài hơn một dòng để xem chữ xuống hàng.\n\n## Cài đặt\nkhông được hiện", zip: folder, sha256: "")
            try await shot(window, folder, "28-co-ban-moi")
            store.updateStep = .downloading(0.45)
            try await shot(window, folder, "36-dang-tai")
            store.updateStep = nil
            store.dialog = .update(store.update!)
            try await shot(window, folder, "29-cap-nhat")
            exit(0)
        }
        if env["HAMUSIC_SIDEBAR"] != nil { try await sidebar(store, window, folder); exit(0) }
        if button?.window == nil { print("không có icon menu bar", button as Any) }
        if let button, let bar = button.window {
            let mini = AppDelegate.miniPlayer(store) {}
            mini.behavior = .applicationDefined
            mini.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            try await Task.sleep(for: .seconds(1))
            if let shown = mini.contentViewController?.view.window {
                print("hở so với menu bar:", bar.frame.minY - shown.frame.maxY, "popover:", shown.frame, "thanh:", bar.frame)
                try await shot(shown, folder, "mini")
            }
            mini.close()
            if env["HAMUSIC_MINI"] != nil { exit(0) }
        }
        store.showNowPlaying = true
        try await shot(window, folder, "dai-1")
        store.showSampleQueue(true)
        try await shot(window, folder, "dai-2-hang-doi")
        print("tối thiểu:", window.minSize, window.contentMinSize)
        window.setContentSize(NSSize(width: 1000, height: 560))
        try await shot(window, folder, "dai-3-nho-nhat")
        store.showSampleQueue(false)
        try await shot(window, folder, "dai-5-tat-hang-doi")
        store.showSampleQueue(true)
        store.showNowPlaying = false
        try await shot(window, folder, "dai-4-cua-so")
        exit(0)
    }

    private static func scroll(_ view: NSView?, by y: CGFloat) {
        if let list = view as? NSScrollView, let document = list.documentView, document.frame.height > list.frame.height + 50 {
            list.contentView.scroll(to: NSPoint(x: list.contentView.bounds.minX, y: y))
            list.reflectScrolledClipView(list.contentView)
        }
        view?.subviews.forEach { scroll($0, by: y) }
    }

    /// HAMUSIC_MEDIA=trong: vừa mở, chưa phát gì. Phải nhận được phím, và lệnh phát gửi từ tiến trình khác phải ra nhạc. Chỉ dùng loa câm, xong thì gỡ loa.
    private static func idleMedia(_ store: Store) async throws {
        guard let player = store.localPlayer, player.available else { print("HỎNG: không có loa câm"); exit(3) }
        store.select(player)
        print("hàng đợi:", store.current?.title ?? "trống"); fflush(stdout)
        var keys: MediaKeys? = MediaKeys(store)
        for _ in 0..<250 where !store.isPlaying { try await Task.sleep(for: .milliseconds(100)) }
        print(store.isPlaying ? "đạt: phím Play phát \(store.current?.title ?? "?")" : "HỎNG: không phát"); fflush(stdout)
        try await Task.sleep(for: .seconds(1))
        if store.isPlaying { store.playPause(); try await Task.sleep(for: .seconds(1)) }
        // gỡ loa xong app nhìn sang loa khác đang phát, đừng khai báo thay cho nó
        withExtendedLifetime(keys) {}
        keys = nil
        await store.local.stop()
        try await Task.sleep(for: .milliseconds(500))
        try await store.client?.run("players/remove", ["player_id": player.id])
    }

    /// HAMUSIC_MEDIA=1: khai báo với macOS rồi giữ mở 25 giây, để gửi thử lệnh media từ tiến trình khác.
    private static func media(_ store: Store) async throws {
        // không có loa giả thì phát trên máy này, không ra tiếng; loa này tự nối nên phải chờ
        for _ in 0..<40 where store.localPlayer?.available != true { try await Task.sleep(for: .milliseconds(250)) }
        if env["HAMUSIC_MEDIA"] == "trong" { return try await idleMedia(store) }
        guard let player = store.players.first(where: { $0.available && $0.name == "Phòng khách" }) ?? store.localPlayer else { print("HỎNG: không có loa"); exit(3) }
        store.select(player)
        store.play(Array(try await store.client?.library(.track).prefix(5) ?? []))
        try await Task.sleep(for: .seconds(2))
        let keys = MediaKeys(store)
        var last = ""
        // HAMUSIC_MEDIA=dung: đang tạm dừng, lấy lại phím khi người dùng bấm vào cửa sổ
        let paused = env["HAMUSIC_MEDIA"] == "dung"
        if paused { store.playPause(); try await Task.sleep(for: .seconds(1)) }
        for step in 0..<250 {
            if paused, step == 70 { NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: nil) }
            let now = "\(store.isPlaying ? "phát" : "dừng") \(store.current?.title ?? "không có")"
            if now != last { print(now); fflush(stdout); last = now }
            try await Task.sleep(for: .milliseconds(100))
        }
        withExtendedLifetime(keys) {}
    }

    /// HAMUSIC_INSTALL=<app giả bản cũ>: tải bản thật trên GitHub, thay app giả rồi thoát như khi bấm Cập nhật. Không mở lại.
    private static func installFlow(_ store: Store, _ bundle: URL) async throws {
        guard let release = try await Updater.check() else { exit(3) }
        store.update = release
        nonisolated(unsafe) var parts: [Double] = []
        try await Updater.install(release, over: bundle) { parts.append($0) }
        print(parts.count > 2 && parts == parts.sorted() && parts.last == 1 ? "đạt:" : "HỎNG:", "báo tiến trình", parts.map { Int($0 * 100) })
        store.updateStep = .reopening
        print("gọi thoát"); fflush(stdout)
        NSApp.quitFromTask()
    }

    /// HAMUSIC_SCAN=<file .mp3.off trong thư mục nhạc của server thử>: đổi tên thành .mp3 rồi quét, danh sách phải tự hiện bài mới.
    /// Bài phải có tên riêng, trùng với bài có sẵn thì server gộp làm một.
    private static func scan(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        let off = URL(filePath: ProcessInfo.processInfo.environment["HAMUSIC_SCAN"]!), file = off.deletingPathExtension()
        var filter = LibraryFilter.saved(.track)
        filter.sort = .added
        store.go(.radio)
        filter.save(.track)
        store.go(.library(.track))
        try await shot(window, folder, "50-truoc-quet")
        try FileManager.default.moveItem(at: off, to: file)
        store.scan()
        try await Task.sleep(for: .milliseconds(200))
        print(store.scanning ? "đạt:" : "HỎNG:", "báo đang quét")
        for _ in 0..<300 where store.scanning { try await Task.sleep(for: .milliseconds(100)) }
        print(!store.scanning && store.libraryScans > 0 ? "đạt:" : "HỎNG:", "quét xong")
        try await shot(window, folder, "51-sau-quet")
        print(store.message == "Có thêm 1 bài mới." ? "đạt:" : "HỎNG:", "báo số bài mới", store.message ?? "")
        filter.sort = .recent
        filter.save(.track)
        store.go(.radio); try await Task.sleep(for: .milliseconds(300)); store.go(.library(.track))
        window.setContentSize(NSSize(width: 1300, height: 760))
        try await shot(window, folder, "52-rong")
        window.setContentSize(NSSize(width: 760, height: 600))
        try await shot(window, folder, "53-hep")
        try FileManager.default.moveItem(at: file, to: off)
        LibraryFilter().save(.track)
    }

    /// HAMUSIC_ERASE=1: xoá một bài và một playlist từ file, xem mục Đã xoá, khôi phục.
    private static func erase(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        func check(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<100 { if ok() { return print("đạt:", what) }; try await Task.sleep(for: .milliseconds(100)) }
            print("HỎNG:", what, store.message ?? "")
        }
        guard let song = try await store.client?.library(.track).first(where: { $0.favorite == nil }),
              let list = store.playlists.first(where: { $0.isMyPlaylist && !$0.isKeptByServer }) else { return print("HỎNG: thiếu bài hoặc playlist từ file") }
        store.go(.library(.track))
        store.dialog = .erase(song)
        try await shot(window, folder, "40-hoi-xoa-bai")
        store.dialog = nil
        store.erase(song)
        try await check("xoá bài") { store.isErased(song) && store.message?.hasPrefix("Đã xoá") == true }
        try await shot(window, folder, "41-con-lai")
        erased = true
        try await shot(window, folder, "42-da-xoa")
        store.restore(song)
        try await check("khôi phục bài") { !store.isErased(song) && store.message?.hasPrefix("Đã khôi phục") == true }
        try await shot(window, folder, "43-da-xoa-trong")
        erased = false
        store.go(.collection(list))
        store.dialog = .delete(list)
        try await shot(window, folder, "44-hoi-xoa-playlist")
        store.dialog = nil
        store.delete(list)
        try await check("xoá playlist từ file") { !store.playlists.contains { $0.uri == list.uri } && store.route != .collection(list) }
        store.go(.library(.playlist))
        try await Task.sleep(for: .seconds(1))
        erased = true
        try await shot(window, folder, "45-playlist-da-xoa")
        store.restore(list)
        try await check("khôi phục playlist") { store.playlists.contains { $0.uri == list.uri } }
        erased = false
    }

    /// HAMUSIC_FOLDER=<thư mục nhạc của server thử>: mở bài trên YouTube, nối thư mục, rồi XOÁ THẬT file của bài đầu tiên có link.
    private static func folders(_ store: Store, _ window: NSWindow, _ folder: URL, _ root: URL) async throws {
        func check(_ what: String, _ ok: () async -> Bool) async throws {
            for _ in 0..<100 { if await ok() { return print("đạt:", what) }; try await Task.sleep(for: .milliseconds(100)) }
            print("HỎNG:", what, store.message ?? "")
        }
        guard let client = store.client, let source = try await client.fileSources().first else { return print("HỎNG: thiếu nguồn file") }
        store.folders = [:]
        let songs = try await client.library(.track)
        guard let song = songs.first(where: { $0.videoId != nil && $0.isOnlyFiles }), let plain = songs.first(where: { $0.videoId == nil }) else { return print("HỎNG: thiếu bài có link hoặc bài không link") }
        let list = try await client.createPlaylist("Thử xoá file")
        try await client.add(songs.map(\.uri), toPlaylist: list)
        store.reloadPlaylists()
        try await check("thấy playlist") { store.myPlaylists.contains { $0.uri == list.uri } }
        guard let inList = try await client.tracks(in: list).first(where: song.isSame) else { return print("HỎNG: playlist thiếu bài") }
        store.go(.library(.track))
        for (what, item) in [("thư viện", song), ("playlist", inList)] {
            opened = nil
            store.openOnYouTube(item)
            try await check("mở đúng video từ \(what)") { opened == YouTube.page(song.videoId!) }
        }
        opened = nil
        store.openOnYouTube(plain)
        try await check("không có link thì tìm theo tên") { opened?.path() == "/results" }

        store.dialog = .erase(song)
        try await Task.sleep(for: .seconds(1))
        try await shot(window, folder, "70-chua-noi")
        store.dialog = .folders
        try await Task.sleep(for: .seconds(1))
        try await shot(window, folder, "71-o-nhac")
        do { try await store.connect(FileManager.default.temporaryDirectory, to: source, remember: false); print("HỎNG: nhận thư mục sai") } catch { print("đạt: từ chối thư mục sai:", error.localizedDescription) }
        // chọn sâu một cấp vẫn phải ra đúng gốc
        let path = song.files[0].path
        try await store.connect(root.appending(path: path).deletingLastPathComponent(), to: source, remember: false)
        try await check("nhận ra thư mục gốc") { await store.folder(of: source.id)?.resolvingSymlinksInPath().pathComponents == root.resolvingSymlinksInPath().pathComponents }
        store.dialog = nil
        try await Task.sleep(for: .milliseconds(400))
        store.dialog = .folders
        try await Task.sleep(for: .seconds(1))
        try await shot(window, folder, "72-da-noi")
        store.dialog = .erase(inList)
        try await Task.sleep(for: .seconds(1))
        try await shot(window, folder, "73-xoa-ca-file")
        store.dialog = nil
        let full = try await client.item(uri: inList.uri), files = await store.located(full)
        print(files.count == 1 ? "đạt:" : "HỎNG:", "tìm thấy file", files.map(\.lastPathComponent))
        store.erase(full, files: files)
        try await check("xoá file") { store.message?.hasPrefix("Đã xoá") == true && !FileManager.default.fileExists(atPath: files[0].path(percentEncoded: false)) }
        try await check("mất khỏi thư viện và playlist") {
            let left = (try? await client.library(.track)) ?? [song], tracks = (try? await client.tracks(in: list)) ?? [song]
            return !left.contains(where: song.isSame) && !tracks.contains(where: song.isSame)
        }
        _ = try await client.scan(localOnly: true)
        try await Task.sleep(for: .seconds(6))
        let after = try await client.library(.track)
        print(after.count == songs.count - 1 && !after.contains(where: song.isSame) ? "đạt:" : "HỎNG:", "quét lại không quay về, các bài khác còn nguyên")
        try await shot(window, folder, "74-con-lai")
        try await client.removeFromLibrary(list)
    }

    /// HAMUSIC_RADIO=1: chụp trang Radio và các bài của một bộ. Chỉ xem, không phát, nên dùng được với server trong LAN.
    private static func radio(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        store.go(.radio)
        for _ in 0..<80 where !store.shelf.answered { try await Task.sleep(for: .milliseconds(250)) }
        for mix in store.shelf.mixes { print(mix.group, mix.title, "·", mix.detail, "·", mix.tracks.count) }
        if let error = store.shelf.error { print("HỎNG:", error) }
        try await shot(window, folder, "36-radio")
        scroll(window.contentView, by: 560)
        try await shot(window, folder, "37-radio-cuon")
        guard let mix = store.shelf.mixes.first else { return print("HỎNG: không có bộ nào") }
        store.go(.mix(mix))
        try await shot(window, folder, "38-cac-bai")
        store.back()
        store.shelf.remember(mix.tracks[0])
        window.setContentSize(NSSize(width: 1000, height: 560))
        try await shot(window, folder, "39-radio-cua-ban")
        store.shelf.forget(mix.tracks[0])
    }

    /// HAMUSIC_STYLE=1: menu lọc, gắn thể loại, bài cùng style, lưu radio. Tạo rồi tự xoá dữ liệu thử.
    private static func style(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        func check(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<100 { if ok() { return print("đạt:", what) }; try await Task.sleep(for: .milliseconds(100)) }
            print("HỎNG:", what, store.message ?? "")
        }
        let name = "Drill thử"
        let songs = Array(try await store.client?.library(.track).filter { !$0.aliases.contains { $0.hasPrefix("test") } }.prefix(6) ?? [])
        store.go(.library(.track))
        try await Task.sleep(for: .seconds(1))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 300, y: window.contentView!.bounds.height - 78), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        try await shot(window, folder, "30-menu-loc")
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!, atStart: false)
        store.go(.radio)
        store.tag(songs, add: [name], remove: [])
        try await check("gắn thể loại") { store.genres.contains { $0.name == name } }
        store.dialog = .tag([songs[0]])
        try await shot(window, folder, "31-gan-the-loai")
        store.dialog = nil
        store.go(.similar(songs[0]))
        try await shot(window, folder, "32-cung-style")
        store.go(.radio)
        store.saveRadio(songs[0])
        try await check("lưu radio") { store.playlists.contains { $0.isSavedRadio && $0.title == name } }
        try await shot(window, folder, "33-radio")
        if let radio = store.playlists.first(where: { $0.isSavedRadio && $0.title == name }) {
            store.go(.collection(radio))
            try await shot(window, folder, "34-trang-radio")
            store.delete(radio)
            try await check("bỏ radio") { !store.playlists.contains { $0.uri == radio.uri } }
        }
        if let genre = store.genres.first(where: { $0.name == name }) { try await store.client?.removeFromLibrary(genre) }
        store.go(.radio)
        try await shot(window, folder, "35-radio-trong")
    }

    /// HAMUSIC_KNOB=1: kéo thanh âm lượng và thanh tua ở thanh phát và màn Đang phát, bắt đầu từ chỗ lệch dưới thanh để thử vùng bắt chuột.
    private static func knob(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        try await Task.sleep(for: .seconds(1.5))
        let size = window.contentView!.bounds.size
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) async throws {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            try await Task.sleep(for: .milliseconds(60))
        }
        func drag(_ name: String, from: CGFloat, to: CGFloat, y: CGFloat, value: () -> Double) async throws {
            let before = value()
            try await mouse(.leftMouseDown, from, y)
            for step in 1...6 { try await mouse(.leftMouseDragged, from + (to - from) * CGFloat(step) / 6, y) }
            try await Task.sleep(for: .milliseconds(300))
            try save(try capture(window), folder, name)
            try await mouse(.leftMouseUp, to, y)
            try await Task.sleep(for: .milliseconds(400))
            print(value() > before + 10 ? "đạt:" : "HỎNG:", name, before, "→", value())
        }
        func position() -> Double { store.progress.position(at: .now, duration: store.current?.duration ?? 0) }
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            try await mouse(.leftMouseDown, x, y); try await mouse(.leftMouseUp, x, y)
            try await Task.sleep(for: .milliseconds(500))
        }
        // người dùng có thể đang rê chuột trên cùng máy: chuột thật có số thứ tự khác 0, chặn lại để không phá phép thử
        var real = 0
        let guardian = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown]) { event in
            if event.eventNumber != 0 { real += 1; return nil }
            return event
        }
        defer { if let guardian { NSEvent.removeMonitor(guardian) }; print("chuột thật đã chặn:", real) }
        // kéo được thì bảng đang mở, không đổi thì bảng đã đóng
        try await click(1129, 712)
        try await drag("70-am-luong", from: 990, to: 1050, y: 649) { store.player?.volume ?? 0 }
        for level in [0.0, 20, 50, 90] {
            store.setVolume(level)
            try await Task.sleep(for: .milliseconds(600))
            try save(try capture(window), folder, "78-muc-\(Int(level))")
        }
        try await click(600, 300)
        let level = store.player?.volume
        try await click(1010, 649)
        print(store.player?.volume == level ? "đạt:" : "HỎNG:", "bấm ra ngoài thì đóng bảng âm lượng")
        try save(try capture(window), folder, "71-dong-bang")
        try await drag("71-tua", from: 600, to: 760, y: 734, value: position)
        try save(try capture(window), folder, "72-tha-ra")
        store.showNowPlaying = true
        store.setVolume(20)
        store.seek(to: 20)
        try await Task.sleep(for: .seconds(1.5))
        try await drag("73-tua-dang-phat", from: 500, to: 650, y: 543, value: position)
        try await drag("74-am-luong-dang-phat", from: 500, to: 650, y: 677) { store.player?.volume ?? 0 }
        store.showNowPlaying = false
        store.setVolume(100)
        try await shot(window, folder, "75-thanh-phat")
        window.setContentSize(NSSize(width: 1000, height: 560))
        try await shot(window, folder, "76-thanh-phat-nho")
        store.showQueue = true
        try await shot(window, folder, "77-thanh-phat-hep")
    }

    /// HAMUSIC_MOTION=1: chụp liên tiếp từng hiệu ứng chuyển động (hoặc chỉ vài cái: HAMUSIC_MOTION=a,l), tên ảnh là số mili giây kể từ lúc bấm.
    private static func motion(_ store: Store, _ window: NSWindow, _ folder: URL) async throws {
        let only = env["HAMUSIC_MOTION"]!.split(separator: ",")
        func film(_ name: String, seconds: Double = 0.9, _ act: () -> Void) async throws {
            guard only == ["1"] || only.contains(where: name.hasPrefix) else { act(); return try await Task.sleep(for: .milliseconds(300)) }
            try await Task.sleep(for: .seconds(1.5))
            let start = ContinuousClock.now
            var frames: [(Int, CGImage)] = []
            act()
            while start.duration(to: .now) < .seconds(seconds) {
                let time = Int(start.duration(to: .now) / .milliseconds(1))
                frames.append((time, try capture(window)))
                try await Task.sleep(for: .milliseconds(25))
            }
            for (time, image) in frames { try save(image, folder, String(format: "%@-%04d", name, time)) }
            let gaps = zip(frames.dropFirst(), frames).map { $0.0 - $1.0 }
            print(name, frames.count, "ảnh, khựng lâu nhất", gaps.max() ?? 0, "ms")
        }
        try await film("a-trang-bai-hat", seconds: 1.6) { store.go(.library(.track)) }
        let songs = try await store.client?.library(.track) ?? []
        try await film("b-tha-tim") { store.toggleLike(songs[1]) }
        try await film("c-trang-album", seconds: 1.6) { store.go(.library(.album)) }
        try await film("d-quay-lai", seconds: 1.6) { store.back() }
        try await film("e-yeu-thich", seconds: 1.4) { store.go(.favorites(.track)) }
        try await film("f-bo-thich") { store.toggleLike(songs[1]) }
        try await film("g-doi-the", seconds: 1.4) { store.switchTab(.favorites(.album)) }
        try await film("h-tim-kiem", seconds: 2.2) { store.query = "bài" }
        try await film("i-tim-tiep", seconds: 1.8) { store.query = "bài 1" }
        try await film("j-xoa-tu-khoa") { store.query = "" }
        try await film("k-dang-phat") { store.showNowPlaying = true }
        try await film("l-doi-bai", seconds: 1.4) { store.next() }
        try await film("m-tam-dung") { store.playPause() }
        try await film("n-dong") { store.showNowPlaying = false }
        if let playlist = store.playlists.first {
            try await film("o-playlist", seconds: 1.6) { store.go(.collection(playlist)) }
        }
    }

    private static func shot(_ window: NSWindow, _ folder: URL, _ name: String) async throws {
        try await Task.sleep(for: .seconds(2.5))
        try save(try capture(window), folder, name)
    }

    private static func save(_ image: CGImage, _ folder: URL, _ name: String) throws {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
    }

    private static func capture(_ window: NSWindow) throws -> CGImage {
        // cacheDisplay không vẽ được kính; app được phép chụp cửa sổ của chính nó mà không cần quyền quay màn hình
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()
        else { throw CocoaError(.featureUnsupported) }
        return image
    }
}
#endif
