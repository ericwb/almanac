import SwiftUI
import XCTest
@testable import Almanac

@MainActor
final class WindowFrameTests: XCTestCase {
    func testReopensAtLastSize() async throws {
        let key = "testWindowFrame"
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }

        func open() async throws -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 900, height: 600),
                             styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Color.clear.frame(minWidth: 200, minHeight: 200)
                .background(WindowFrameSaver(name: key)))
            try await Task.sleep(for: .milliseconds(200))
            return w
        }
        let first = try await open()
        let wanted = NSRect(x: 140, y: 120, width: 1010, height: 655)
        first.setFrame(wanted, display: true)
        first.close()

        let second = try await open()
        XCTAssertEqual(second.frame, wanted)
        second.close()
    }
}
