// Draws the app icon and writes Resources/AppIcon.icns.
// usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // Rounded-square background, macOS icon grid (~80% of canvas).
    let inset = s * 0.1
    let bg = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bgPath = CGPath(roundedRect: bg, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)
    ctx.addPath(bgPath); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(srgbRed: 0.85, green: 0.16, blue: 0.16, alpha: 1).cgColor,
                                   NSColor(srgbRed: 0.62, green: 0.06, blue: 0.10, alpha: 1).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    ctx.resetClip()

    // White page.
    let pw = s * 0.40, ph = s * 0.50
    let page = CGRect(x: (s - pw) / 2, y: s * 0.30, width: pw, height: ph)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(CGPath(roundedRect: page, cornerWidth: s * 0.03, cornerHeight: s * 0.03, transform: nil))
    ctx.fillPath()
    // Text lines.
    ctx.setFillColor(NSColor(white: 0.75, alpha: 1).cgColor)
    for i in 0..<5 {
        let w = pw * (i == 4 ? 0.45 : 0.72)
        ctx.fill(CGRect(x: page.minX + pw * 0.14, y: page.maxY - ph * 0.2 - CGFloat(i) * ph * 0.13,
                        width: w, height: ph * 0.05))
    }
    // Compression arrows (pointing inward).
    ctx.setFillColor(NSColor.white.cgColor)
    func arrow(_ y: CGFloat, up: Bool) {
        let w = s * 0.16, h = s * 0.09, cx = s / 2
        let p = CGMutablePath()
        if up {
            p.move(to: CGPoint(x: cx, y: y + h)); p.addLine(to: CGPoint(x: cx - w / 2, y: y)); p.addLine(to: CGPoint(x: cx + w / 2, y: y))
        } else {
            p.move(to: CGPoint(x: cx, y: y)); p.addLine(to: CGPoint(x: cx - w / 2, y: y + h)); p.addLine(to: CGPoint(x: cx + w / 2, y: y + h))
        }
        p.closeSubpath(); ctx.addPath(p); ctx.fillPath()
    }
    arrow(s * 0.14, up: true)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote \(out.path)" : "iconutil failed")
