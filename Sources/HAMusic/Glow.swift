import Accelerate
import AppKit
import HAMusicCore
import SwiftUI

/// Màu và quầng sáng của một bìa album. Tính một lần bằng CPU trên ảnh 96px rồi phóng to,
/// nên lúc hiển thị không tốn GPU để làm mờ liên tục.
struct Palette: Equatable {
    let key: URL
    /// Phủ kín khung, dùng làm nền cửa sổ.
    let backdrop: NSImage
    /// Viền tan dần ra ngoài, dùng đặt sau bìa. Rộng gấp đôi bìa.
    let halo: NSImage
    let hue: Double
    let saturation: Double

    static func == (a: Palette, b: Palette) -> Bool { a.key == b.key }

    /// Bìa đen trắng không có màu chủ đạo.
    func accent(_ scheme: ColorScheme) -> Color? {
        guard saturation > 0.12 else { return nil }
        return scheme == .dark
            ? Color(hue: hue, saturation: min(saturation, 0.5), brightness: 1)
            : Color(hue: hue, saturation: max(saturation, 0.6), brightness: 0.7)
    }
}

enum Glow {
    private static let side = 96

    static func make(_ image: CGImage, key: URL) -> Palette? {
        guard let backdrop = render(image, canvas: side, inset: 0, radius: 45, passes: 2),
              let halo = render(image, canvas: side * 2, inset: side / 2, radius: 41, passes: 2) else { return nil }
        let (hue, saturation) = dominant(image)
        return Palette(key: key, backdrop: NSImage(cgImage: backdrop, size: .zero),
                       halo: NSImage(cgImage: halo, size: .zero), hue: hue, saturation: saturation)
    }

    private static func context(_ side: Int) -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
    }

    private static func render(_ image: CGImage, canvas: Int, inset: Int, radius: UInt32, passes: Int) -> CGImage? {
        guard let from = context(canvas), let to = context(canvas) else { return nil }
        from.interpolationQuality = .medium
        from.draw(image, in: CGRect(x: inset, y: inset, width: canvas - inset * 2, height: canvas - inset * 2))
        var a = buffer(from), b = buffer(to)
        var clear: [UInt8] = [0, 0, 0, 0]
        let edge = vImage_Flags(inset == 0 ? kvImageEdgeExtend : kvImageBackgroundColorFill)
        for _ in 0..<passes {
            guard vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, radius, radius, &clear, edge) == kvImageNoError else { return nil }
            swap(&a, &b)
        }
        return (passes % 2 == 0 ? from : to).makeImage()
    }

    private static func buffer(_ c: CGContext) -> vImage_Buffer {
        vImage_Buffer(data: c.data, height: vImagePixelCount(c.height), width: vImagePixelCount(c.width), rowBytes: c.bytesPerRow)
    }

    /// Nhóm màu theo sắc độ, màu càng tươi càng nặng ký.
    private static func dominant(_ image: CGImage) -> (Double, Double) {
        guard let c = context(24) else { return (0, 0) }
        c.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return (0, 0) }
        var weight = [Double](repeating: 0, count: 12), x = weight, y = weight, sat = weight
        for i in 0..<(24 * 24) {
            let r = Double(p[i * 4 + 1]) / 255, g = Double(p[i * 4 + 2]) / 255, b = Double(p[i * 4 + 3]) / 255
            let high = max(r, g, b), span = high - min(r, g, b)
            guard span > 0.05, high > 0.1 else { continue }
            var hue = high == r ? (g - b) / span : high == g ? (b - r) / span + 2 : (r - g) / span + 4
            hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            let s = span / high, w = s * s * high, bin = min(Int(hue * 12), 11)
            weight[bin] += w
            x[bin] += cos(hue * 2 * .pi) * w; y[bin] += sin(hue * 2 * .pi) * w; sat[bin] += s * w
        }
        guard let top = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[top] > 4 else { return (0, 0) }
        let hue = (atan2(y[top], x[top]) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
        return (hue, sat[top] / weight[top])
    }
}

/// Lớp kính nhìn xuyên xuống màn hình phía sau cửa sổ.
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Lấy màu từ bìa bài đang phát cho cả giao diện. Gắn vào gốc của mọi cửa sổ có thể mở một mình.
struct CoverColors: ViewModifier {
    @Environment(Store.self) private var store

    private var url: URL? { store.current?.artwork.flatMap { store.address?.imageURL($0, pixels: 160) } }

    func body(content: Content) -> some View {
        content.task(id: url) {
            guard let url else { return withAnimation(.easeInOut(duration: 0.8)) { store.palette = nil } }
            guard store.palette?.key != url else { return }
            let next = await ArtworkLoader.shared.palette(url)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.8)) { store.palette = next } }
        }
    }
}

/// Nền cửa sổ: kính trong suốt, nhuộm màu bìa đang phát.
struct Backdrop: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var strength = 1.0

    var body: some View {
        ZStack {
            if opaque { Color(nsColor: .windowBackgroundColor) } else { WindowGlass() }
            if let palette = store.palette {
                GeometryReader { geo in
                    Image(nsImage: palette.backdrop).resizable().interpolation(.high)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .saturation(scheme == .dark ? 1.35 : 1.5)
                .opacity(min(store.theme.glow * strength * (scheme == .dark ? 0.55 : 0.4), 1))
                .id(palette.key)
                .transition(.opacity)
                // nền đang mờ đi bị SwiftUI đẩy xuống đáy, dưới lớp kính, làm cửa sổ chớp xám khi đổi bài
                .zIndex(1)
            }
            // giữ chữ luôn đọc được trên mọi màu bìa
            (scheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.42)).zIndex(2)
        }
        .accessibilityHidden(true)
    }
}

/// Bìa có quầng sáng cùng màu tỏa ra phía sau.
struct GlowArtwork: View {
    @Environment(Store.self) private var store
    let image: ItemImage?
    let size: CGFloat
    var symbol = "music.note"
    var strength = 1.0
    /// Độ rộng quầng sáng so với bìa.
    var spread = 2.0
    @State private var palette: Palette?

    private var url: URL? { image.flatMap { store.address?.imageURL($0, pixels: 160) } }

    var body: some View {
        Artwork(image: image, size: size, symbol: symbol, corner: max(store.theme.cornerRadius, size * 0.06), keepsOld: true)
            .shadow(color: .black.opacity(0.25), radius: size * 0.05, y: size * 0.03)
            .background {
                if let palette {
                    Image(nsImage: palette.halo).resizable().interpolation(.high)
                        .frame(width: size * spread, height: size * spread)
                        .saturation(1.6)
                        .opacity(min(store.theme.glow * strength, 1))
                        .offset(y: size * 0.03)
                        .allowsHitTesting(false)
                        .id(palette.key).transition(.opacity)
                }
            }
            .task(id: url) {
                guard let url else { palette = nil; return }
                let next = await ArtworkLoader.shared.palette(url)
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.6)) { palette = next } }
            }
    }
}
