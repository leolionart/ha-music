import AppKit
import ImageIO
import HAMusicCore
import SwiftUI

/// Ảnh bìa: bản gốc nằm trên đĩa, trong RAM chỉ giữ bản đã thu nhỏ đúng cỡ hiển thị.
@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private let memory = NSCache<NSString, NSImage>()
    private let session: URLSession
    private var running: [String: Task<NSImage?, Never>] = [:]

    private init() {
        memory.totalCostLimit = 16 << 20
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 200 << 20)
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config)
    }

    func cached(_ url: URL, _ pixels: Int) -> NSImage? { memory.object(forKey: Self.key(url, pixels)) }

    private static func key(_ url: URL, _ pixels: Int) -> NSString { "\(pixels)|\(url.absoluteString)" as NSString }

    func load(_ url: URL, pixels: Int) async -> NSImage? {
        if let hit = cached(url, pixels) { return hit }
        let key = Self.key(url, pixels)
        if let task = running[key as String] { return await task.value }
        let session = session
        let task = Task<NSImage?, Never> {
            guard let cg = await Self.fetch(url, pixels, session) else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }
        running[key as String] = task
        let image = await task.value
        running[key as String] = nil
        if let image { memory.setObject(image, forKey: key, cost: pixels * pixels * 4) }
        return image
    }

    /// Bìa nhỏ của bài đang phát, giữ riêng vì bộ đệm có thể đã dọn mất nó.
    var small: (image: ItemImage, picture: NSImage)?

    private var palettes: [Palette] = []

    func palette(_ url: URL) async -> Palette? {
        if let hit = palettes.first(where: { $0.key == url }) { return hit }
        guard let made = await Self.makePalette(url, session) else { return nil }
        if !palettes.contains(made) { palettes.append(made) }
        if palettes.count > 6 { palettes.removeFirst() }
        return made
    }

    private nonisolated static func makePalette(_ url: URL, _ session: URLSession) async -> Palette? {
        guard let image = await fetch(url, 96, session) else { return nil }
        return Glow.make(image, key: url)
    }

    func clear() { memory.removeAllObjects(); palettes = []; small = nil }

    private nonisolated static func fetch(_ url: URL, _ pixels: Int, _ session: URLSession) async -> CGImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}

struct Artwork: View {
    @Environment(Store.self) private var store
    let image: ItemImage?
    let size: CGFloat
    var symbol = "music.note"
    var corner: CGFloat?
    /// Có tên thì ô chưa có ảnh được tô màu riêng theo tên.
    var seed: String?
    /// Giữ bìa cũ tới khi có bìa mới rồi mờ dần sang. Không dùng cho dòng danh sách vì sẽ hiện nhầm bìa bài khác.
    var keepsOld = false
    @State private var loaded: NSImage?

    private var pixels: Int { Int(size * 2) }
    private var url: URL? { image.flatMap { store.address?.imageURL($0, pixels: pixels) } }

    /// hashValue đổi sau mỗi lần mở app nên tự tính để màu cố định.
    private static func hue(_ text: String) -> Double {
        Double(text.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value } % 360) / 360
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner ?? store.theme.cornerRadius, size / 2), style: .continuous)
        ZStack {
            if let seed, image == nil {
                let hue = Self.hue(seed)
                shape.fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.95), Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.6)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                shape.fill(.quaternary)
            }
            if let loaded {
                Image(nsImage: loaded).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size).clipped()
                    .id(ObjectIdentifier(loaded)).transition(.opacity)
            } else {
                Image(systemName: symbol).font(.system(size: size * (seed == nil ? 0.32 : 0.42)))
                    .foregroundStyle(seed != nil && image == nil ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.tertiary))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
        .onChange(of: loaded) { if keepsOld, pixels <= 120, let image, let loaded { ArtworkLoader.shared.small = (image, loaded) } }
        .task(id: url) {
            guard let url else { loaded = nil; return }
            if let hit = ArtworkLoader.shared.cached(url, pixels) {
                withAnimation(keepsOld && loaded != nil ? .easeInOut(duration: 0.4) : nil) { loaded = hit }
                return
            }
            if !keepsOld { loaded = nil }
            // mở màn Đang phát: dùng tạm bìa nhỏ của thanh phát, khỏi hiện ô xám
            else if loaded == nil, image != nil, ArtworkLoader.shared.small?.image == image { loaded = ArtworkLoader.shared.small?.picture }
            let result = await ArtworkLoader.shared.load(url, pixels: pixels)
            if !Task.isCancelled { withAnimation(.easeOut(duration: keepsOld ? 0.4 : 0.25)) { loaded = result } }
        }
    }
}
