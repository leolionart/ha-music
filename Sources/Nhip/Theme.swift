import AppKit
import SwiftUI

/// Mọi thông số giao diện nằm ở đây. File theme.json ghi đè từng giá trị, không cần build lại.
struct Theme: Decodable, Equatable {
    /// "auto" lấy màu từ bìa đang phát.
    var accent = "auto"
    /// Độ mạnh của màu bìa trên nền và quầng sáng, 0 để tắt.
    var glow = 1.0
    var fontSize = 13.0
    var rowHeight = 52.0
    var artworkSize = 38.0
    var cardSize = 164.0
    var cornerRadius = 8.0
    var sidebarWidth = 220.0
    var queueWidth = 290.0
    var showAlbumColumn = true
    var showMenuBarIcon = true

    enum CodingKeys: String, CodingKey {
        case accent, glow, fontSize, rowHeight, artworkSize, cardSize, cornerRadius
        case sidebarWidth, queueWidth, showAlbumColumn, showMenuBarIcon
    }

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>, _ value: inout Double) throws {
            if let v = try c.decodeIfPresent(Double.self, forKey: key) { value = min(max(v, range.lowerBound), range.upperBound) }
        }
        accent = try c.decodeIfPresent(String.self, forKey: .accent) ?? accent
        try number(.glow, 0...2, &glow)
        try number(.fontSize, 9...24, &fontSize)
        try number(.rowHeight, 24...120, &rowHeight)
        try number(.artworkSize, 0...110, &artworkSize)
        try number(.cardSize, 80...400, &cardSize)
        try number(.cornerRadius, 0...60, &cornerRadius)
        try number(.sidebarWidth, 140...400, &sidebarWidth)
        try number(.queueWidth, 200...500, &queueWidth)
        showAlbumColumn = try c.decodeIfPresent(Bool.self, forKey: .showAlbumColumn) ?? showAlbumColumn
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? showMenuBarIcon
    }

    static var file: URL {
        URL.applicationSupportDirectory.appending(path: "Nhip/theme.json")
    }

    static func load() throws -> Theme {
        guard FileManager.default.fileExists(atPath: file.path) else { return Theme() }
        return try JSONDecoder().decode(Theme.self, from: Data(contentsOf: file))
    }

    /// Tạo file mẫu với đủ các giá trị mặc định ở lần mở đầu tiên.
    static func createFileIfNeeded() throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
        {
          "accent": "auto",
          "glow": 1,
          "fontSize": 13,
          "rowHeight": 52,
          "artworkSize": 38,
          "cardSize": 164,
          "cornerRadius": 8,
          "sidebarWidth": 220,
          "queueWidth": 290,
          "showAlbumColumn": true,
          "showMenuBarIcon": true
        }

        """.utf8).write(to: file)
    }

    /// nil nghĩa là lấy màu từ bìa.
    var fixedAccent: Color? { Color(hex: accent) }
}

extension Color {
    init?(hex: String) {
        let text = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard text.count == 6, let v = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}
