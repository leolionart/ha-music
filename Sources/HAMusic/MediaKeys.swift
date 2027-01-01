import AppKit
import CoreAudio
import MediaPlayer
import HAMusicCore
import notify

/// Phím media, tai nghe và Control Center, dùng được cả khi đang ở app khác.
/// macOS chỉ chuyển phím cho app đã khai báo đang phát gì, kể cả khi nhạc ra loa khác.
@MainActor
final class MediaKeys {
    private let store: Store
    private var cover: (url: URL, image: NSImage)?
    private var loading: Task<Void, Never>?
    private var ownChange = Date.distantPast
    private var flips = 0
    private var settling: Task<Void, Never>?
    private var vacancy: Task<Void, Never>?

    init(_ store: Store) {
        self.store = store
        let center = MPRemoteCommandCenter.shared()
        on(center.togglePlayPauseCommand, startsMusic: true) { $0.playPause() }
        on(center.playCommand, startsMusic: true) { if !$0.isPlaying { $0.playPause() } }
        on(center.pauseCommand) { if $0.isPlaying { $0.playPause() } }
        on(center.nextTrackCommand) { $0.next() }
        on(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            return MainActor.assumeIsolated { self?.run { $0.seek(to: seconds) } ?? .commandFailed }
        }
        observe()
        // macOS bắn thông báo này khi app đang giữ phím chuyển giữa phát và dừng; không kèm trạng thái
        var token: Int32 = 0
        notify_register_dispatch("com.apple.MediaRemote.nowPlayingActivePlayersIsPlayingDidChange", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.holderChanged() }
        }
        // bắn khi phím chuyển sang app khác hoặc không còn ai giữ; cũng không kèm là ai
        notify_register_dispatch("com.apple.MediaRemote.activePlayerPathDidChange", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fillVacancy() }
        }
        fillVacancy()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.claim() }
        }
    }

    /// macOS gửi phím cho app *bắt đầu* phát gần nhất và không tự trả lại: một video 5 giây trên trình duyệt là đủ mất phím.
    /// Khai báo lại trạng thái để lượt "bắt đầu phát" mới nhất là của app này.
    private func claim() {
        declare(store.isPlaying ? .paused : .playing)
        declare(store.isPlaying ? .playing : .paused)
    }

    /// Không app nào giữ phím thì macOS mở Apple Music khi bấm Play, kể cả khi app này đang mở mà chưa phát lần nào.
    /// Chờ một lát rồi nhận phím, trừ khi app khác đang ra tiếng: phím đang là của nó.
    private func fillVacancy() {
        vacancy?.cancel()
        vacancy = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, !Self.othersSounding() { claim() }
        }
    }

    private static func othersSounding() -> Bool {
        #if DEBUG
        if Preview.ignoresOthers { return false }
        #endif
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
            var address = address(selector), size = UInt32(MemoryLayout<UInt32>.size), value: UInt32 = 0
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return false }
        var apps = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &apps) == noErr else { return false }
        return apps.contains { number($0, kAudioProcessPropertyIsRunningOutput) == 1 && number($0, kAudioProcessPropertyPID) != UInt32(getpid()) }
    }

    private func declare(_ state: MPNowPlayingPlaybackState) {
        let center = MPNowPlayingInfoCenter.default()
        if center.playbackState != state { ownChange = .now }
        center.playbackState = state
    }

    /// Nhạc ở đây vẫn phát mà thông báo không do app này gây ra: app khác đang giữ phím vừa dừng, lấy phím về.
    private func holderChanged() {
        guard store.isPlaying, Date.now.timeIntervalSince(ownChange) > 1.5 else { return }
        flips += 1
        settling?.cancel()
        settling = Task {
            // video ngắt giây lát rồi chạy tiếp thì có hai thông báo, không lấy phím của nó
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let stopped = flips % 2 == 1
            flips = 0
            if stopped, store.isPlaying { claim() }
        }
    }

    private func on(_ command: MPRemoteCommand, startsMusic: Bool = false, _ action: @escaping @MainActor (Store) -> Void) {
        command.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return .commandFailed }
                // vừa mở máy, chưa nối xong hoặc hàng đợi trống
                if startsMusic, self.store.phase != .signedOut, self.store.phase != .ready || self.store.current == nil {
                    self.store.playFromIdle()
                    return .success
                }
                return self.run(action)
            }
        }
    }

    private func run(_ action: @MainActor (Store) -> Void) -> MPRemoteCommandHandlerStatus {
        guard store.phase == .ready, store.current != nil else { return .noActionableNowPlayingItem }
        action(store)
        return .success
    }

    private func observe() {
        withObservationTracking { publish() } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let item = store.current else {
            center.nowPlayingInfo = nil
            declare(.paused)
            return
        }
        let progress = store.progress
        let elapsed = progress.elapsed + (progress.running ? Date.now.timeIntervalSince(progress.at) : 0)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.media?.artistLine ?? "",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(elapsed, 0),
            MPNowPlayingInfoPropertyPlaybackRate: store.isPlaying ? 1.0 : 0.0,
        ]
        if let album = item.media?.album?.name { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = item.duration, duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration } else { info[MPNowPlayingInfoPropertyIsLiveStream] = true }
        if let url = item.artwork.flatMap({ store.address?.imageURL($0, pixels: 512) }) {
            if let cover, cover.url == url { info[MPMediaItemPropertyArtwork] = Self.artwork(cover.image) } else { load(url) }
        }
        center.nowPlayingInfo = info
        declare(store.isPlaying ? .playing : .paused)
    }

    private func load(_ url: URL) {
        loading?.cancel()
        loading = Task {
            guard let image = await ArtworkLoader.shared.load(url, pixels: 512), !Task.isCancelled else { return }
            cover = (url, image)
            publish()
        }
    }

    /// Hệ thống gọi hàm này ở luồng khác, nên nó không được thuộc về main actor.
    private nonisolated static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
