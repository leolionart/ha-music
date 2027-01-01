// Vẽ Resources/AppIcon.icns: swift scripts/make-icon.swift
import AppKit

let set = FileManager.default.temporaryDirectory.appending(path: "HAMusic.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let box = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: box, xRadius: 186, yRadius: 186).cgPath
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35)); c.addPath(shape); c.setFillColor(color(0.3, 0.1, 0.5)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(shape); c.clip()
    let base = CGGradient(colorsSpace: space, colors: [color(1, 0.48, 0.36), color(0.93, 0.2, 0.5), color(0.33, 0.14, 0.72)] as CFArray, locations: [0, 0.48, 1])!
    c.drawLinearGradient(base, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    let light = CGGradient(colorsSpace: space, colors: [color(1, 0.86, 0.7, 0.6), color(1, 0.8, 0.7, 0)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(light, startCenter: CGPoint(x: 300, y: 850), startRadius: 0, endCenter: CGPoint(x: 300, y: 850), endRadius: 520, options: [])
    // nhịp sóng, có quầng sáng
    c.setShadow(offset: .zero, blur: 46, color: color(1, 0.85, 0.9, 0.85))
    c.setFillColor(color(1, 1, 1, 0.96))
    for (i, h) in [190.0, 350, 500, 290, 410, 170].enumerated() {
        c.addPath(CGPath(roundedRect: CGRect(x: 229 + Double(i) * 100, y: 512 - h / 2, width: 66, height: h), cornerWidth: 33, cornerHeight: 33, transform: nil))
    }
    c.fillPath(); c.restoreGState()
    c.addPath(NSBezierPath(roundedRect: box.insetBy(dx: 3, dy: 3), xRadius: 183, yRadius: 183).cgPath); c.setStrokeColor(color(1, 1, 1, 0.28)); c.setLineWidth(6); c.strokePath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(filePath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
exit(tool.terminationStatus)
