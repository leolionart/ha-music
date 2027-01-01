import Foundation

public struct AudioFormat: Decodable, Hashable, Sendable {
    public enum Quality: Int, Comparable, Sendable {
        case lossless, hiRes
        public static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
    }

    public let codec: String
    public let sampleRate: Double
    public let bitDepth: Int

    enum CodingKeys: String, CodingKey {
        case contentType = "content_type", codecType = "codec_type", sampleRate = "sample_rate", bitDepth = "bit_depth"
    }

    // như ContentType.is_lossless của Music Assistant
    private static let lossless: Set = ["flac", "alac", "wav", "aiff", "ape", "tak", "wv", "wavpack", "wmal", "wmalossless", "truehd"]

    private static func isLossless(_ codec: String) -> Bool {
        lossless.contains(codec) || isDSD(codec) || codec.hasPrefix("pcm") || codec.range(of: "^[sf](16|24|32|64)le$", options: .regularExpression) != nil
    }
    private static func isDSD(_ codec: String) -> Bool { codec.hasPrefix("dsd") || codec == "dsf" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let content = ((try? c.decode(String.self, forKey: .contentType)) ?? "").lowercased()
        let inner = ((try? c.decode(String.self, forKey: .codecType)) ?? "").lowercased()
        // m4a có thể chứa ALAC (không nén mất) hoặc AAC, nên ưu tiên codec bên trong
        codec = inner.isEmpty || inner == "?" ? content : inner
        sampleRate = (try? c.decode(Double.self, forKey: .sampleRate)) ?? 0
        bitDepth = (try? c.decode(Int.self, forKey: .bitDepth)) ?? 0
    }

    /// nil với nhạc nén mất dữ liệu hoặc không rõ định dạng.
    public var quality: Quality? {
        guard Self.isLossless(codec) else { return nil }
        return Self.isDSD(codec) || bitDepth > 16 || sampleRate > 48000 ? .hiRes : .lossless
    }

    public var detail: String {
        let rate = (sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "vi")))
        return Self.isDSD(codec) ? "DSD" : "\(codec.uppercased()) \(bitDepth)-bit / \(rate) kHz"
    }
}
