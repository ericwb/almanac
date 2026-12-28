import AppKit
import DockIcon
import XCTest

final class DockIconTests: XCTestCase {
    private func png(_ iso: String, _ locale: String = "en_US") throws -> Data {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = try XCTUnwrap(try? Date("\(iso)T23:30:00-08:00", strategy: .iso8601))
        let image = DockIcon.image(for: date, calendar: cal, locale: Locale(identifier: locale))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try data.write(to: URL(fileURLWithPath: "\(dir)/dock-\(iso)-\(locale).png"))
        }
        return data
    }

    func testIconChangesWithTheDate() throws {
        XCTAssertNotEqual(try png("2026-12-27"), try png("2026-12-28"))
        XCTAssertNotEqual(try png("2026-12-01"), try png("2026-12-08"), "same weekday, different day")
        XCTAssertNotEqual(try png("2026-12-27"), try png("2026-12-27", "de_DE"))
    }

    func testObserverFiresOnDayChange() {
        let fired = expectation(description: "day changed")
        let observer = DayObserver { fired.fulfill() }
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        withExtendedLifetime(observer) { wait(for: [fired], timeout: 2) }
    }
}
