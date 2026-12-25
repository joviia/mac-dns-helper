// 用法：swift scripts/make-icon.swift App/Assets.xcassets/AppIcon.appiconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.62, blue: 0.75, alpha: 1),
               ending: NSColor(srgbRed: 0.05, green: 0.27, blue: 0.48, alpha: 1))!.draw(in: shape, angle: -90)
    let bolt = NSBezierPath()
    let points: [(CGFloat, CGFloat)] = [(0.56, 0.80), (0.31, 0.46), (0.48, 0.46), (0.44, 0.20), (0.69, 0.55), (0.52, 0.55)]
    for (i, p) in points.enumerated() {
        let point = NSPoint(x: p.0 * s, y: p.1 * s)
        if i == 0 { bolt.move(to: point) } else { bolt.line(to: point) }
    }
    bolt.close()
    NSColor.white.setFill()
    bolt.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)@\(scale)x.png"
        try render(size * scale).write(to: out.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: json, options: .prettyPrinted)
    .write(to: out.appendingPathComponent("Contents.json"))
