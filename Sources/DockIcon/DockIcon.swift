import AppKit

/// The date icon: red weekday over a large day number, as on Apple's Calendar.
/// Shared by the app (while running) and the Dock plug-in (while it isn't).
public enum DockIcon {
    public static func image(for date: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> NSImage {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.locale = locale
        style.timeZone = calendar.timeZone
        let weekday = date.formatted(style)
        let day = "\(calendar.component(.day, from: date))"

        return NSImage(size: NSSize(width: 512, height: 512), flipped: false) { _ in
            let page = NSRect(x: 50, y: 50, width: 412, height: 412)
            let shape = NSBezierPath(roundedRect: page, xRadius: 93, yRadius: 93)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.3)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = NSSize(width: 0, height: -5)
            shadow.set()
            NSColor.white.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: .white, ending: NSColor(white: 0.94, alpha: 1))!.draw(in: shape, angle: -90)

            // `baseline` is where the text sits; long weekday names shrink to fit.
            func draw(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, baseline: CGFloat) {
                var font = NSFont.systemFont(ofSize: size, weight: weight)
                let width = (s as NSString).size(withAttributes: [.font: font]).width
                if width > 340 { font = .systemFont(ofSize: size * 340 / width, weight: weight) }
                let text = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
                text.draw(at: NSPoint(x: page.midX - text.size().width / 2, y: baseline + font.descender))
            }
            draw(weekday, size: 88, weight: .semibold, color: NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1), baseline: 352)
            draw(day, size: 270, weight: .regular, color: NSColor(white: 0.13, alpha: 1), baseline: 116)
            return true
        }
    }
}

/// Calls back on the main thread whenever the current date may have changed:
/// at midnight, on wake after midnight, and when the clock, time zone or region is changed.
public final class DayObserver {
    private var tokens: [NSObjectProtocol] = []

    public init(_ changed: @escaping () -> Void) {
        for name in [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
                     NSLocale.currentLocaleDidChangeNotification] as [Notification.Name] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in changed() })
        }
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}
