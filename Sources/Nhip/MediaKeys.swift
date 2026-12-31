import AppKit
import MediaPlayer
import NhipCore

/// Phím media, tai nghe và Control Center, dùng được cả khi đang ở app khác.
/// macOS chỉ chuyển phím cho app đã khai báo đang phát gì, kể cả khi nhạc ra loa khác.
@MainActor
final class MediaKeys {
    private let store: Store
    private var cover: (url: URL, image: NSImage)?
    private var loading: Task<Void, Never>?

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
            center.playbackState = .stopped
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
        center.playbackState = store.isPlaying ? .playing : .paused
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
