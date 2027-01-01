import AppKit
import MediaPlayer
import NhipCore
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

    init(_ store: Store) {
        self.store = store
        let center = MPRemoteCommandCenter.shared()
        on(center.togglePlayPauseCommand) { $0.playPause() }
        on(center.playCommand) { if !$0.isPlaying { $0.playPause() } }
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
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.claim() }
        }
    }

    /// macOS gửi phím cho app *bắt đầu* phát gần nhất và không tự trả lại: một video 5 giây trên trình duyệt là đủ mất phím.
    /// Khai báo lại trạng thái để lượt "bắt đầu phát" mới nhất là của app này.
    private func claim() {
        guard store.current != nil else { return }
        declare(store.isPlaying ? .paused : .playing)
        declare(store.isPlaying ? .playing : .paused)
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

    private func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Store) -> Void) {
        command.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.run(action) ?? .commandFailed } }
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
            declare(.stopped)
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
