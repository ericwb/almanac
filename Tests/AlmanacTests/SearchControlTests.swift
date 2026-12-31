import SwiftUI
import XCTest
@testable import Almanac

@MainActor
final class SearchControlTests: XCTestCase {
    /// Search field top right, results below it, calendar everywhere else.
    func testClickingElsewhereClosesSearchButResultsDoNot() async throws {
        let model = AppModel(demo: true, pasteboard: .withUniqueName())
        defer { model.pasteboard.releaseGlobally() }
        let root = VStack(spacing: 0) {
            HStack(spacing: 0) { Spacer(); SearchControl() }.frame(height: 40)
            HStack(spacing: 0) { Color.clear; Color.clear.frame(width: 100).background(SearchRegion()) }
        }.frame(width: 400, height: 300).environment(model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        defer { window.close() }
        model.isSearching = true
        model.searchText = "dentist"
        try await Task.sleep(for: .milliseconds(700))

        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                regions(in: window.contentView!).forEach { if $0.onClickAway != nil { $0.handle(e) } }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await click(350, 280)
        XCTAssertTrue(model.isSearching, "clicking in the field keeps it open")
        try await click(350, 100)
        XCTAssertTrue(model.isSearching, "clicking a result keeps it open")
        try await click(80, 100)
        XCTAssertFalse(model.isSearching, "clicking the calendar closes it")
        XCTAssertEqual(model.searchText, "")
    }

    private func regions(in v: NSView) -> [SearchRegion.Region] {
        (v as? SearchRegion.Region).map { [$0] } ?? v.subviews.flatMap(regions)
    }
}
