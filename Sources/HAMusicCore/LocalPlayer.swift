@preconcurrency import AVFoundation
import Foundation

/// Lệch giữa đồng hồ server và máy này, tính bằng micro giây. Mẫu đi về nhanh nhất là mẫu đúng nhất.
struct ClockSync {
    private var samples: [(offset: Int64, trip: Int64)] = []
    var isReady: Bool { !samples.isEmpty }
    var offset: Int64 { samples.min { $0.trip < $1.trip }?.offset ?? 0 }

    mutating func add(sent: Int64, serverReceived: Int64, serverSent: Int64, received: Int64) {
        let trip = (received - sent) - (serverSent - serverReceived)
        guard trip >= 0 else { return }
        samples.append((((serverReceived - sent) + (serverSent - received)) / 2, trip))
        if samples.count > 12 { samples.removeFirst() }
    }
}

struct StreamFormat: Equatable {
    var rate: Double, channels: Int, bits: Int
    var frameBytes: Int { channels * bits / 8 }

    /// PCM little-endian xen kênh sang float tách kênh.
    func buffer(_ data: Data) -> AVAudioPCMBuffer? {
        let frames = data.count / frameBytes
        guard frames > 0, [16, 24, 32].contains(bits),
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)), let lanes = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        let size = bits / 8
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for channel in 0..<channels {
                let lane = lanes[channel]
                var at = channel * size
                for frame in 0..<frames {
                    var value: Int32 = 0
                    // dồn lên các byte cao để dấu của mẫu nằm đúng chỗ
                    for byte in 0..<size { value |= Int32(bitPattern: UInt32(raw[at + byte]) << (8 * (4 - size + byte))) }
                    lane[frame] = Float(value) / 2_147_483_648
                    at += frameBytes
                }
            }
        }
        return out
    }
}

/// Bộ phát cho một định dạng. Bài kế tiếp khác tần số thì có bộ phát riêng, xếp lịch gối đầu nên không hở tiếng.
private final class Deck {
    let format: StreamFormat
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let speed = AVAudioUnitVarispeed()
    var chunks: [(time: Int64, data: Data)] = []
    /// Giờ server của mẫu đầu tiên đã xếp lịch, và số mẫu đã xếp từ đó.
    var anchor: Int64?
    var scheduled: Int64 = 0
    var watch: NSObjectProtocol?
    /// Giờ máy (giây) mà mẫu đầu tiên bắt đầu phát.
    var start = 0.0
    /// Mốc đo gần nhất: đồng hồ của thiết bị và số giây nhạc đã phát tới đó.
    var mark: (device: Double, played: Double)?

    init?(_ format: StreamFormat) {
        self.format = format
        guard let audio = AVAudioFormat(standardFormatWithSampleRate: format.rate, channels: AVAudioChannelCount(format.channels)) else { return nil }
        engine.attach(node)
        engine.attach(speed)
        engine.connect(node, to: speed, format: audio)
        engine.connect(speed, to: engine.mainMixerNode, format: audio)
    }

    var latency: Int64 { Int64(engine.outputNode.presentationLatency * 1_000_000) }
    func micros(_ frames: Int64) -> Int64 { Int64(Double(frames) / format.rate * 1_000_000) }
    /// Giờ server của mẫu ngay sau mẫu cuối đã nhận.
    var end: Int64? { chunks.last.map { $0.time + micros(Int64($0.data.count / format.frameBytes)) } }

    /// Giờ máy và số giây nhạc đã phát. Đếm theo đồng hồ thiết bị: `playerTime` của node sai 0,34%
    /// khi thiết bị chạy khác tần số của bài.
    func position() -> (host: Double, device: Double, played: Double)? {
        guard anchor != nil, engine.isRunning, let time = engine.outputNode.lastRenderTime, time.isHostTimeValid, time.isSampleTimeValid else { return nil }
        let host = AVAudioTime.seconds(forHostTime: time.hostTime), device = Double(time.sampleTime) / time.sampleRate
        guard host > start else { return nil }
        guard let mark else { return (host, device, host - start) }
        return (host, device, mark.played + (device - mark.device) * Double(speed.rate))
    }

    func close() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        node.stop()
        engine.stop()
    }
}

/// Biến máy này thành một loa của Music Assistant qua cổng `/sendspin` (giao thức Sendspin, vai trò player).
/// Server gửi PCM không nén, đúng tần số gốc của bài, kèm giờ phát theo đồng hồ của nó, thường sớm khoảng 10 giây.
public actor LocalPlayer {
    public struct Status: Sendable {
        public var connected = false
        public var framesPlayed: Int64 = 0
        public var peak: Float = 0
        /// Lệch so với giờ server muốn, mili giây; dương là phát sớm.
        public var drift: Double?
        public var volume = 0
        /// Tần số lấy mẫu và số bit server đang gửi.
        public var rate: Double?
        public var bits: Int?
    }

    private static let rates = [48000, 44100, 88200, 96000, 176_400, 192_000]

    private let id: String
    private let name: String
    private let silent: Bool
    private let saveVolume: @Sendable (Int) -> Void
    private var volume: Int
    private var muted = false

    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var clock = ClockSync()
    private var lastReply = ContinuousClock.now

    /// Bộ đang phát, rồi đến bộ chờ của định dạng kế tiếp.
    private var decks: [Deck] = []
    /// Card âm thanh thức dậy chậm thì phát trễ lại chừng này, thay vì bỏ mất đoạn đầu bài.
    private var delay: Int64 = 0
    private var status = Status()

    /// `silent` để thử: vẫn chạy đủ đường tiếng nhưng không phát ra loa.
    public init(id: String, name: String, volume: Int, silent: Bool = false, saveVolume: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.id = id
        self.name = String(decoding: name.utf8.prefix(60), as: UTF8.self)
        self.volume = volume
        self.silent = silent
        self.saveVolume = saveVolume
    }

    public func start(address: ServerAddress, token: String) {
        loop?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        loop = Task {
            var wait = 1.0
            while !Task.isCancelled {
                let began = ContinuousClock.now
                try? await self.session(address, token)
                if Task.isCancelled { return }
                if began.duration(to: .now) > .seconds(30) { wait = 1 }
                try? await Task.sleep(for: .seconds(wait))
                wait = min(wait * 2, 30)
            }
        }
    }

    /// Báo cho server biết là rời hẳn, nếu không loa còn hiện thêm 3 phút.
    public func stop() async {
        loop?.cancel()
        loop = nil
        if let socket, status.connected { try? await send(["type": "client/goodbye", "payload": ["reason": "user_request"]], on: socket) }
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        endStream()
    }

    public func current() -> Status {
        var now = status
        now.volume = volume
        now.drift = decks.first.flatMap(drift).map { Double($0) / 1000 }
        now.rate = decks.first?.format.rate
        now.bits = decks.first?.format.bits
        return now
    }

    // MARK: Kết nối

    private static func now() -> Int64 { micros(mach_absolute_time()) }
    private static func micros(_ host: UInt64) -> Int64 { Int64(AVAudioTime.seconds(forHostTime: host) * 1_000_000) }

    private func session(_ address: ServerAddress, _ token: String) async throws {
        let socket = URLSession.shared.webSocketTask(with: address.sendspin)
        self.socket = socket
        clock = ClockSync()
        lastReply = .now
        socket.resume()
        let sync = Task { await self.keepTime(socket) }
        defer {
            sync.cancel()
            socket.cancel(with: .goingAway, reason: nil)
            if self.socket === socket {
                status.connected = false
                endStream()
            }
        }
        try await send(["type": "auth", "token": token], on: socket)
        while !Task.isCancelled {
            switch try await socket.receive() {
            case .string(let text):
                guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let type = message["type"] as? String else { continue }
                try await handle(type, message["payload"] as? [String: Any] ?? [:], socket)
            case .data(let data): receive(data)
            @unknown default: break
            }
        }
    }

    private func send(_ message: [String: Any], on socket: URLSessionWebSocketTask) async throws {
        try await socket.send(.string(String(decoding: JSONSerialization.data(withJSONObject: message), as: UTF8.self)))
    }

    private func handle(_ type: String, _ body: [String: Any], _ socket: URLSessionWebSocketTask) async throws {
        switch type {
        case "auth_ok":
            let formats = Self.rates.map { ["codec": "pcm", "channels": 2, "sample_rate": $0, "bit_depth": 24] as [String: Any] }
            try await send(["type": "client/hello", "payload": [
                "client_id": id, "name": name, "version": 1, "supported_roles": ["player@v1"],
                "device_info": ["product_name": "HA Music", "manufacturer": "HA Music"],
                "player@v1_support": ["supported_formats": formats, "buffer_capacity": 6_000_000],
            ] as [String: Any]], on: socket)
        case "server/hello":
            status.connected = true
            // mở sẵn hệ thống âm thanh, lần đầu có khi mất vài trăm mili giây
            Deck(StreamFormat(rate: 48000, channels: 2, bits: 24))?.engine.prepare()
            try await report(socket)
        case "server/time":
            guard let sent = body["client_transmitted"] as? Int64, let got = body["server_received"] as? Int64, let back = body["server_transmitted"] as? Int64 else { return }
            lastReply = .now
            let first = !clock.isReady
            clock.add(sent: sent, serverReceived: got, serverSent: back, received: Self.now())
            if first { decks.forEach(schedule) }
        case "stream/start":
            guard let player = body["player"] as? [String: Any], player["codec"] as? String == "pcm",
                  let rate = player["sample_rate"] as? Double, let channels = player["channels"] as? Int, let bits = player["bit_depth"] as? Int else { return }
            let new = StreamFormat(rate: rate, channels: channels, bits: bits)
            // đổi định dạng giữa chừng: bộ cũ phát nốt phần đã nhận, bộ mới xếp lịch nối vào
            if decks.last?.format != new { open(new) }
        case "stream/clear":
            let from = body["from_timestamp"] as? Int64 ?? .min
            for deck in decks { deck.chunks.removeAll { $0.time >= from }; restart(deck) }
        case "stream/end": endStream()
        case "server/command":
            guard let player = body["player"] as? [String: Any] else { return }
            if let level = player["volume"] as? Int { volume = min(max(level, 0), 100); saveVolume(volume) }
            if let mute = player["mute"] as? Bool { muted = mute }
            applyVolume()
            try await report(socket)
        default: break
        }
    }

    private func report(_ socket: URLSessionWebSocketTask) async throws {
        try await send(["type": "client/state", "payload": ["available": true, "player": [
            "volume": volume, "muted": muted, "output_delay_ms": 0, "required_lead_time_ms": 600, "min_buffer_ms": 300,
            "supported_commands": ["volume", "mute"],
        ] as [String: Any]] as [String: Any]], on: socket)
    }

    /// Hỏi giờ dày lúc mới nối và khi đang phát, thưa khi rảnh. Server im quá lâu thì nối lại.
    private func keepTime(_ socket: URLSessionWebSocketTask) async {
        var turn = 0
        while !Task.isCancelled {
            if status.connected {
                try? await send(["type": "client/time", "payload": ["client_transmitted": Self.now()]], on: socket)
                turn += 1
            }
            if lastReply.duration(to: .now) > .seconds(30) { return socket.cancel(with: .goingAway, reason: nil) }
            if turn > 8 { correct() }
            try? await Task.sleep(for: .milliseconds(turn <= 8 ? 200 : decks.isEmpty ? 10_000 : 1_000))
        }
    }

    // MARK: Phát

    /// Giờ server ứng với âm thanh cần ra loa ngay lúc này.
    private var due: Int64 { Self.now() + clock.offset - delay }

    private func receive(_ data: Data) {
        // 1 byte loại, 8 byte giờ server (big-endian), còn lại là PCM
        guard data.count > 9, data.first == 4, let deck = decks.last else { return }
        let time = data.dropFirst().prefix(8).reduce(Int64(0)) { $0 << 8 | Int64($1) }
        let pcm = Data(data.dropFirst(9))
        deck.chunks.append((time, pcm))
        if clock.isReady {
            let past = due - 500_000
            if let keep = deck.chunks.firstIndex(where: { $0.time > past }), keep > 0 { deck.chunks.removeFirst(keep) }
        }
        guard let anchor = deck.anchor else { return schedule(deck) }
        // đến trễ hoặc hở mạch thì xếp lại từ đầu theo đúng giờ
        if abs(time - anchor - deck.micros(deck.scheduled)) > 3000 || time < due { restart(deck) } else { enqueue(pcm, deck) }
    }

    private func enqueue(_ pcm: Data, _ deck: Deck) {
        guard let buffer = deck.format.buffer(pcm) else { return }
        deck.node.scheduleBuffer(buffer, completionHandler: nil)
        deck.scheduled += Int64(buffer.frameLength)
    }

    private func schedule(_ deck: Deck) {
        guard deck.anchor == nil, clock.isReady, deck.engine.isRunning, let head = deck.chunks.first else { return }
        let ready = deck.latency + 60_000
        let late = due + ready - head.time
        // chỉ lùi giờ ở đầu luồng; giữa luồng thì giữ đúng giờ server
        if deck.scheduled == 0, decks.count == 1, delay == 0, late > 0, late < 8_000_000 { delay = late }
        guard let first = deck.chunks.firstIndex(where: { $0.time >= due + ready - 5000 }) else { return }
        let time = deck.chunks[first].time
        deck.anchor = time
        deck.scheduled = 0
        for chunk in deck.chunks[first...] { enqueue(chunk.data, deck) }
        let start = Double(time - clock.offset + delay - deck.latency) / 1_000_000
        deck.start = start
        deck.mark = nil
        deck.node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start)))
    }

    private func restart(_ deck: Deck) {
        deck.node.stop()
        deck.speed.rate = 1
        deck.anchor = nil
        schedule(deck)
    }

    private func endStream() {
        decks.forEach { $0.close() }
        decks = []
        delay = 0
    }

    private func open(_ format: StreamFormat, keeping chunks: [(time: Int64, data: Data)] = []) {
        guard let deck = Deck(format) else { return }
        deck.chunks = chunks
        if silent {
            deck.speed.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
                guard let lane = buffer.floatChannelData?[0] else { return }
                var peak: Float = 0
                for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(lane[frame])) }
                let frames = Int64(buffer.frameLength), top = peak
                Task { await self?.heard(frames, top) }
            }
        }
        decks.append(deck)
        applyVolume()
        // đổi tai nghe hay loa của máy thì engine tự dừng, phải dựng lại
        deck.watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: deck.engine, queue: nil) { [weak self] _ in
            Task { await self?.outputChanged() }
        }
        deck.engine.prepare()
        try? deck.engine.start()
        schedule(deck)
    }

    private func outputChanged() {
        guard decks.contains(where: { !$0.engine.isRunning }) else { return }
        let old = decks
        decks = []
        for deck in old {
            deck.close()
            open(deck.format, keeping: deck.chunks)
        }
    }

    private func heard(_ frames: Int64, _ peak: Float) {
        if peak > 0 { status.framesPlayed += frames }
        status.peak = max(status.peak, peak)
    }

    private func applyVolume() {
        let level = Float(volume) / 100
        for deck in decks { deck.engine.mainMixerNode.outputVolume = silent || muted ? 0 : level * level }
    }

    private func drift(_ deck: Deck) -> Int64? {
        guard let anchor = deck.anchor, let now = deck.position() else { return nil }
        return anchor + Int64(now.played * 1_000_000) - (Int64(now.host * 1_000_000) + deck.latency + clock.offset - delay)
    }

    private func correct() {
        // bộ cũ đã phát hết thì bỏ, bộ sau thành bộ chính
        while decks.count > 1, let end = decks[0].end, end + 200_000 < due { decks.removeFirst().close() }
        guard let deck = decks.first, let drift = drift(deck), let now = deck.position() else { return }
        deck.mark = (now.device, now.played)
        if abs(drift) > 150_000 { return restart(deck) }
        // đồng hồ card âm thanh luôn lệch nhẹ so với server: chỉnh tốc độ dưới 0,3%, tai không nhận ra.
        // Trong ngưỡng thì giữ nguyên tốc độ để mẫu đi thẳng ra loa, không phải nội suy.
        if abs(drift) < 1000 { deck.speed.rate = 1 } else if abs(drift) > 8000 || deck.speed.rate != 1 {
            deck.speed.rate = 1 - Float(min(max(Double(drift) / 10_000_000, -0.003), 0.003))
        }
    }
}
