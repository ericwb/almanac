// Draws the app icon: a calendar page with the sun behind a cloud.
// Usage: swift make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw() {
    // 1024-point canvas with Apple's standard icon margin.
    let page = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: page, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 20; shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor.white.setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(white: 0.93, alpha: 1))!.draw(in: page, angle: -90)
    NSColor(srgbRed: 0.98, green: 0.24, blue: 0.22, alpha: 1).setFill()
    NSRect(x: 100, y: 714, width: 824, height: 210).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Sun with rays.
    let c = NSPoint(x: 590, y: 480)
    NSColor(srgbRed: 1, green: 0.76, blue: 0.05, alpha: 1).set()
    for i in 0..<12 {
        let a = CGFloat(i) * .pi / 6, ray = NSBezierPath()
        ray.move(to: NSPoint(x: c.x + cos(a) * 165, y: c.y + sin(a) * 165))
        ray.line(to: NSPoint(x: c.x + cos(a) * 205, y: c.y + sin(a) * 205))
        ray.lineWidth = 26; ray.lineCapStyle = .round; ray.stroke()
    }
    NSBezierPath(ovalIn: NSRect(x: c.x - 130, y: c.y - 130, width: 260, height: 260)).fill()

    // Cloud.
    let cloud = NSBezierPath()
    cloud.windingRule = .nonZero
    cloud.append(NSBezierPath(roundedRect: NSRect(x: 230, y: 215, width: 470, height: 170), xRadius: 85, yRadius: 85))
    cloud.append(NSBezierPath(ovalIn: NSRect(x: 300, y: 245, width: 230, height: 230)))
    cloud.append(NSBezierPath(ovalIn: NSRect(x: 455, y: 255, width: 170, height: 170)))
    NSColor(srgbRed: 0.45, green: 0.68, blue: 0.93, alpha: 1).setFill(); cloud.fill()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
        draw()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
