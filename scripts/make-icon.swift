// Renders the app's icon file, shown in Finder and the installer, with the same
// drawing code as the live Dock icon. An icon file can't change daily, so it shows
// a fixed date: the 17th, as on Apple's Calendar.
// Compiled with Sources/DockIcon/DockIcon.swift by build-app.sh.
// Usage: make-icon <output.iconset>
import AppKit

@main
enum MakeIcon {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 12))!
        let icon = DockIcon.image(for: date, calendar: calendar, locale: Locale(identifier: "en_US"))

        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = size * scale
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                icon.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
            }
        }
    }
}
