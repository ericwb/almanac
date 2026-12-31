import SwiftUI
import XCTest
@testable import Almanac

/// Drives the app model against the in-memory sample calendars.
@MainActor
final class AppModelTests: XCTestCase {
    private var model: AppModel!
    private let cal = Calendar.current

    // A clipboard of its own, so that running the tests doesn't replace what you had copied.
    override func setUp() async throws { model = AppModel(demo: true, pasteboard: .withUniqueName()) }
    override func tearDown() async throws { model.pasteboard.releaseGlobally() }

    private func event(_ title: String) throws -> CalEvent {
        try XCTUnwrap(model.events.events.first { $0.title == title })
    }

    private func has(_ e: CalEvent) -> Bool { model.events.events.contains { $0.id == e.id } }

    func testMoveAndUndo() throws {
        let e = try event("School play"), undo = UndoManager()
        model.move(e, days: 1, startMinutes: 30, endMinutes: 30, undo: undo)
        let moved = try event("School play")
        XCTAssertEqual(moved.start, cal.shift(e.start, days: 1, minutes: 30))
        XCTAssertEqual(moved.end.timeIntervalSince(moved.start), e.end.timeIntervalSince(e.start))
        undo.undo()
        XCTAssertEqual(try event("School play").start, e.start)
    }

    func testEditMenuFollowsTheSelection() throws {
        for key in [AppModel.EventKey.cut, .copy, .paste, .duplicate, .delete] {
            XCTAssertFalse(model.can(key), "nothing selected, nothing copied")
        }
        model.highlighted = try event("School play").id
        XCTAssertTrue(model.can(.cut) && model.can(.copy) && model.can(.duplicate) && model.can(.delete))
        XCTAssertFalse(model.can(.paste))
        model.perform(.copy)
        XCTAssertTrue(model.can(.paste))

        // A holiday can be copied, but not removed.
        model.highlighted = try XCTUnwrap(model.events.events.first { !$0.editable }).id
        XCTAssertTrue(model.can(.copy) && model.can(.duplicate))
        XCTAssertFalse(model.can(.cut) || model.can(.delete))
        XCTAssertFalse(model.perform(.delete))
        XCTAssertNil(model.pendingChange)

        // Paste needs no selection.
        model.highlighted = nil
        XCTAssertTrue(model.can(.paste))
        XCTAssertFalse(model.can(.copy))
    }

    func testEditMenuActions() throws {
        let delegate = AppDelegate()
        delegate.model = model
        XCTAssertEqual(AppDelegate.key(for: #selector(AppDelegate.cut(_:))), .cut)
        XCTAssertEqual(AppDelegate.key(for: #selector(AppDelegate.copy(_:))), .copy)
        XCTAssertEqual(AppDelegate.key(for: #selector(AppDelegate.paste(_:))), .paste)
        XCTAssertEqual(AppDelegate.key(for: #selector(AppDelegate.delete(_:))), .delete)
        XCTAssertNil(AppDelegate.key(for: #selector(NSText.selectAll(_:))))
        // With no calendar window in front, as in a test run, the items stay off.
        model.highlighted = try event("School play").id
        let item = NSMenuItem(title: "Copy", action: #selector(AppDelegate.copy(_:)), keyEquivalent: "c")
        XCTAssertFalse(delegate.validateMenuItem(item))
        delegate.copy(nil)
        XCTAssertNil(model.clipboard)
    }

    func testDeleteAndUndo() throws {
        let e = try event("School play"), undo = UndoManager()
        model.undoManager = undo
        model.delete(e)
        XCTAssertNil(model.pendingChange, "an ordinary event goes without a question")
        XCTAssertFalse(has(e))
        XCTAssertEqual(undo.undoActionName, "Delete Event")
        undo.undo()
        XCTAssertEqual(try event("School play"), e)
        XCTAssertTrue(undo.canRedo)
        undo.redo()
        XCTAssertFalse(has(e))
        undo.undo()
        XCTAssertEqual(try event("School play"), e)
    }

    func testCutCanBeUndone() throws {
        let e = try event("School play"), undo = UndoManager()
        model.undoManager = undo
        model.cut(e)
        XCTAssertNil(model.pendingChange)
        XCTAssertFalse(has(e))
        undo.undo()
        XCTAssertEqual(try event("School play").start, e.start)
        XCTAssertNotNil(model.clipboard)
    }

    /// The guest list can't be written back, so there is nothing honest to offer:
    /// the question is still asked.
    func testDeletingAnEventWithGuestsCannotBeUndone() throws {
        let undo = UndoManager()
        model.undoManager = undo
        let e = try event("Planning")
        XCTAssertNotEqual(e.guests, .none)
        model.delete(e)
        XCTAssertTrue(has(e), "not before the answer")
        try XCTUnwrap(model.pendingChange).apply(.thisEvent)
        XCTAssertFalse(has(e))
        XCTAssertFalse(undo.canUndo)
    }

    func testDeletingFutureEventsCannotBeUndone() throws {
        let undo = UndoManager()
        model.undoManager = undo
        let e = try event("School play")
        XCTAssertTrue(model.events.delete(e, span: .futureEvents, undo: undo))
        XCTAssertFalse(has(e))
        XCTAssertFalse(undo.canUndo)
    }

    /// With no way to undo it, a delete is confirmed as it always was.
    func testDeleteAsksWhenItCannotBeUndone() throws {
        let e = try event("School play")
        model.undoManager = nil
        model.delete(e)
        XCTAssertTrue(has(e))
        XCTAssertEqual(model.pendingChange?.isDelete, true)
        try XCTUnwrap(model.pendingChange).apply(.thisEvent)
        XCTAssertFalse(has(e))
    }

    func testEventsWithACallLinkAreMarked() throws {
        XCTAssertTrue(try event("Stand-up").hasCall, "link in the URL")
        XCTAssertTrue(try event("Planning").hasCall, "link in the notes")
        XCTAssertFalse(try event("School play").hasCall)

        // Follows the event as it is edited.
        var d = EventDraft(try event("School play"))
        d.notes = "https://teams.microsoft.com/l/meetup-join/19%3ameeting"
        model.save(d)
        XCTAssertTrue(try event("School play").hasCall)
        d = EventDraft(try event("School play"))
        d.notes = "Programme: https://example.com/play"
        model.save(d)
        XCTAssertFalse(try event("School play").hasCall, "an ordinary link is not a call")
    }

    func testCopyGoesToTheSystemClipboardAsText() throws {
        let yoga = try event("Yoga")
        model.copy(yoga)
        let text = try XCTUnwrap(model.pasteboard.string(forType: .string))
        XCTAssertEqual(text, yoga.text())
        let lines = yoga.text(locale: Locale(identifier: "en_US")).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "Yoga")
        XCTAssertTrue(lines[1].contains("6:00") && lines[1].contains("7:00") && lines[1].contains("PM"), lines[1])
        XCTAssertEqual(lines[2], "Community Center")

        // A link that is already in the notes isn't repeated; one that isn't gets its own line.
        let planning = try event("Planning").text()
        XCTAssertEqual(planning.components(separatedBy: "meet.google.com").count, 2)
        XCTAssertTrue(try event("Stand-up").text().hasSuffix("https://zoom.us/j/1234567890"))

        // All-day: the days, with no times and without the day after the last one.
        let trip = try XCTUnwrap(model.events.events.first { $0.title == "Sam’s Birthday" })
        let when = trip.text(locale: Locale(identifier: "en_US")).components(separatedBy: "\n")[1]
        XCTAssertFalse(when.contains(":") || when.contains("–"), when)
    }

    func testPasteStopsOnceSomethingElseIsCopied() throws {
        model.copy(try event("Yoga"))
        XCTAssertTrue(model.can(.paste))
        // As when text is copied in another app.
        model.pasteboard.clearContents()
        model.pasteboard.setString("something else", forType: .string)
        XCTAssertNil(model.clipboard)
        XCTAssertFalse(model.can(.paste))
        let count = model.events.events.count
        model.paste(on: .now)
        XCTAssertEqual(model.events.events.count, count)
    }

    func testNewEventsCanBeUndone() throws {
        let undo = UndoManager()
        model.undoManager = undo
        func count(_ title: String) -> Int { model.events.events.filter { $0.title == title }.count }

        model.newEvent(on: model.date)
        var d = try XCTUnwrap(model.draft)
        d.title = "Picnic"
        model.save(d)
        XCTAssertEqual(undo.undoActionName, "New Event")
        XCTAssertEqual(count("Picnic"), 1)
        undo.undo()
        XCTAssertEqual(count("Picnic"), 0)
        XCTAssertEqual(undo.redoActionName, "New Event")
        undo.redo()
        XCTAssertEqual(count("Picnic"), 1)
        undo.undo()
        XCTAssertEqual(count("Picnic"), 0)

        let play = try event("School play")
        model.duplicate(play)
        XCTAssertEqual(undo.undoActionName, "Duplicate Event")
        XCTAssertEqual(count("School play"), 2)
        undo.undo()
        XCTAssertEqual(count("School play"), 1)
        XCTAssertTrue(has(play), "the original is the one that stays")

        model.copy(play)
        model.paste(on: play.start)
        XCTAssertEqual(undo.undoActionName, "Paste Event")
        XCTAssertEqual(count("School play"), 2)
        undo.undo()
        XCTAssertEqual(count("School play"), 1)
        undo.redo()
        XCTAssertEqual(count("School play"), 2)
    }

    func testEditsCanBeUndone() throws {
        let undo = UndoManager()
        model.undoManager = undo
        let play = try event("School play")

        var d = EventDraft(play)
        d.title = "School concert"
        d.location = "Main hall"
        model.save(d)
        XCTAssertEqual(undo.undoActionName, "Edit Event")
        XCTAssertFalse(model.events.events.contains { $0.title == "School play" })
        undo.undo()
        XCTAssertEqual(try event("School play"), play)
        undo.redo()
        XCTAssertEqual(try event("School concert").location, "Main hall")
        undo.undo()
        XCTAssertEqual(try event("School play"), play)

        let other = try XCTUnwrap(model.events.writableCalendars.first { $0.id != play.calendarID })
        model.move(play, toCalendar: other.id)
        XCTAssertEqual(undo.undoActionName, "Change Calendar")
        XCTAssertEqual(try event("School play").calendarID, other.id)
        undo.undo()
        XCTAssertEqual(try event("School play"), play)
    }

    /// Each step back undoes one thing, latest first.
    func testUndoGoesBackOneChangeAtATime() throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        let play = try event("School play")
        func step(_ work: () -> Void) { undo.beginUndoGrouping(); work(); undo.endUndoGrouping() }

        step { model.duplicate(play) }
        step { var d = EventDraft(play); d.title = "School concert"; model.save(d) }
        step { model.delete(play) }
        XCTAssertFalse(has(play))
        undo.undo()
        XCTAssertEqual(try event("School concert").id, play.id)
        undo.undo()
        XCTAssertEqual(model.events.events.filter { $0.title == "School play" }.count, 2)
        undo.undo()
        XCTAssertEqual(model.events.events.filter { $0.title == "School play" }.count, 1)
        XCTAssertFalse(undo.canUndo)
    }

    func testResizeCannotInvert() throws {
        let e = try event("School play")
        model.move(e, days: 0, startMinutes: 0, endMinutes: 30, undo: nil)
        XCTAssertEqual(try event("School play").end, e.end.addingTimeInterval(1800))
        model.move(try event("School play"), days: 0, startMinutes: 0, endMinutes: -600, undo: nil)
        XCTAssertEqual(try event("School play").end, e.end.addingTimeInterval(1800))
    }

    func testReadOnlyEventsDoNotMove() throws {
        let e = try event("Christmas Day")
        model.move(e, days: 1, startMinutes: 0, endMinutes: 0, undo: nil)
        XCTAssertEqual(try event("Christmas Day").start, e.start)
    }

    func testCreateEditDelete() throws {
        model.newEvent(on: model.date)
        var d = try XCTUnwrap(model.draft)
        d.title = "Picnic"
        model.save(d)
        var e = try event("Picnic")
        XCTAssertTrue(cal.isDate(e.start, inSameDayAs: model.date))

        // Turning it into a two-day all-day event covers both days, and survives a second edit unchanged.
        d = EventDraft(e)
        d.isAllDay = true
        d.end = cal.adding(days: 1, to: d.start)
        model.save(d)
        for _ in 0..<2 {
            e = try event("Picnic")
            XCTAssertEqual(cal.days(from: e.start, to: e.lastInstant), 1)
            model.save(EventDraft(e))
        }

        model.delete(try event("Picnic"))
        XCTAssertTrue(model.events.events.contains { $0.title == "Picnic" }, "nothing is deleted before confirmation")
        try XCTUnwrap(model.pendingChange).apply(.thisEvent)
        XCTAssertFalse(model.events.events.contains { $0.title == "Picnic" })
    }

    func testMonthScrollingUpdatesTitleMonth() {
        model.mode = .month
        let start = model.date
        model.scrollMonth(weeks: 5)
        XCTAssertFalse(cal.isDate(model.date, equalTo: start, toGranularity: .month))
        model.scrollMonth(weeks: -5)
        XCTAssertTrue(cal.isDate(model.date, equalTo: start, toGranularity: .month))
        model.step(1)
        XCTAssertEqual(cal.component(.day, from: model.date), 1)
    }

    func testWeekViewScrollsByDays() {
        model.mode = .week
        model.go(to: .now)
        let start = cal.startOfWeek(for: .now), day = model.date
        XCTAssertEqual(model.weekStart, start, "Today lines the week up")

        // A swipe moves by days: the seven days shown need not be a calendar week.
        model.swipe(days: 2)
        XCTAssertEqual(model.weekStart, cal.adding(days: 2, to: start))
        XCTAssertEqual(model.date, cal.adding(days: 2, to: day), "the selected day keeps its column")
        model.swipe(days: -3)
        XCTAssertEqual(model.weekStart, cal.adding(days: -1, to: start))

        // The arrows move a week from wherever that is.
        model.step(1)
        XCTAssertEqual(model.weekStart, cal.adding(days: 6, to: start))
        XCTAssertEqual(model.date, cal.adding(days: 6, to: day))
        model.step(-1)
        XCTAssertEqual(model.weekStart, cal.adding(days: -1, to: start))

        // Going to a day lines the week up again.
        model.go(to: .now)
        XCTAssertEqual(model.weekStart, start)

        // In the Day view a swipe is a day, and the week follows the day.
        model.mode = .day
        model.swipe(days: 1)
        XCTAssertEqual(model.date, cal.adding(days: 1, to: day))
        XCTAssertEqual(model.weekStart, cal.startOfWeek(for: model.date))
    }

    func testHighlightIsDroppedWhenItsEventLeavesView() throws {
        let e = try event("School play")
        model.highlighted = e.id
        model.step(1)
        XCTAssertNil(model.highlighted, "moving to another page")
        model.highlighted = e.id
        model.mode = .day
        model.modeChanged()
        XCTAssertNil(model.highlighted, "switching view")
        model.highlighted = e.id
        model.delete(e)
        XCTAssertNil(model.highlighted, "deleting it")
    }

    func testEventMenuActions() throws {
        let e = try event("School play")
        func plays() -> [CalEvent] { model.events.events.filter { $0.title == "School play" } }
        XCTAssertEqual(plays().count, 1)

        // Duplicate: a second event at the same time, with its own identity.
        model.duplicate(e)
        XCTAssertEqual(plays().count, 2)
        XCTAssertEqual(Set(plays().map(\.id)).count, 2)
        XCTAssertEqual(Set(plays().map(\.start)), [e.start])

        // Move to another calendar: the same event, in the new calendar.
        model.move(e, toCalendar: "work")
        XCTAssertEqual(plays().first { $0.id == e.id }?.calendarID, "work")
        model.move(e, toCalendar: "holidays")
        XCTAssertEqual(plays().first { $0.id == e.id }?.calendarID, "work", "read-only calendars are not a destination")

        // Copy and paste: a new event two days on, same time of day and length.
        XCTAssertNil(model.clipboard)
        model.copy(e)
        let day = cal.adding(days: 2, to: e.start)
        model.paste(on: cal.startOfDay(for: day))
        let pasted = try XCTUnwrap(plays().first { cal.isDate($0.start, inSameDayAs: day) })
        XCTAssertEqual(pasted.start, cal.shift(e.start, days: 2, minutes: 0))
        XCTAssertEqual(pasted.end.timeIntervalSince(pasted.start), e.end.timeIntervalSince(e.start))
        XCTAssertEqual(plays().count, 3)

        // Cut: on the clipboard, and gone once the delete is confirmed.
        let lunch = try event("Lunch")
        model.cut(lunch)
        XCTAssertEqual(model.clipboard?.title, "Lunch")
        try XCTUnwrap(model.pendingChange).apply(.thisEvent)
        XCTAssertFalse(model.events.events.contains { $0.id == lunch.id })
    }

    func testKeysForOpeningAndMoving() {
        typealias Key = AppModel.EventKey
        func plain(_ code: UInt16) -> Key? { Key(command: false, plain: true, character: "", keyCode: code) }
        XCTAssertEqual(Key(command: true, plain: false, character: "e", keyCode: 14), .edit)
        XCTAssertEqual(Key(command: true, plain: false, character: "i", keyCode: 34), .info)
        XCTAssertEqual([36, 76].map(plain), [.edit, .edit], "Return and Enter")
        XCTAssertEqual(plain(53), .deselect)
        XCTAssertEqual([125, 126, 123, 124].map(plain), [.next, .previous, .earlierDay, .laterDay])
        XCTAssertEqual(plain(48), .tabNext)
        XCTAssertEqual(Key(command: false, plain: false, shift: true, character: "\u{19}", keyCode: 48), .tabPrevious)
        XCTAssertNil(Key(command: false, plain: false, shift: true, character: "", keyCode: 125), "Shift with an arrow")
        XCTAssertNil(Key(command: false, plain: false, character: "", keyCode: 36), "Return with other modifiers")
    }

    func testReturnEditsAndEscapeDeselects() throws {
        typealias Key = AppModel.EventKey
        for key in [Key.edit, .info, .deselect, .tabNext, .tabPrevious, .earlierDay, .laterDay] {
            XCTAssertFalse(model.perform(key), "nothing selected")
        }
        let play = try event("School play")
        model.highlighted = play.id
        XCTAssertTrue(model.perform(.edit))
        XCTAssertEqual(model.draft?.existing?.id, play.id)
        model.draft = nil

        // The details open where the event is drawn; with nowhere known, the key is passed on.
        XCTAssertFalse(model.perform(.info))
        model.anchors[play.id] = "there"
        XCTAssertTrue(model.perform(.info))
        XCTAssertEqual(model.selection, "there")

        XCTAssertTrue(model.perform(.deselect))
        XCTAssertNil(model.highlighted)
        XCTAssertNil(model.selection)
        XCTAssertFalse(model.perform(.deselect), "Escape is passed on when there is nothing to drop")

        // A holiday can be looked at, not edited.
        let holiday = try XCTUnwrap(model.events.events.first { !$0.editable })
        model.highlighted = holiday.id
        XCTAssertFalse(model.perform(.edit))
        XCTAssertNil(model.draft)
    }

    func testArrowsMoveTheSelection() throws {
        model.mode = .week
        model.modeChanged()
        model.go(to: .now)
        let all = model.selectable
        XCTAssertGreaterThan(all.count, 5)
        XCTAssertEqual(all.map(\.start), all.map(\.start).sorted())
        let days = try XCTUnwrap(model.visibleDays)
        XCTAssertTrue(all.allSatisfy { $0.start < days.end && $0.end > days.start }, "only what is on show")

        // Down from nothing selects something; then it walks through them in order and stops at the end.
        XCTAssertTrue(model.perform(.next))
        XCTAssertNotNil(model.highlightedEvent)
        model.highlighted = all[0].id
        for e in all.dropFirst() {
            XCTAssertTrue(model.perform(.next))
            XCTAssertEqual(model.highlighted, e.id)
        }
        XCTAssertTrue(model.perform(.next))
        XCTAssertEqual(model.highlighted, all.last?.id, "stays on the last")
        XCTAssertTrue(model.perform(.tabPrevious))
        XCTAssertEqual(model.highlighted, all[all.count - 2].id)
        XCTAssertTrue(model.perform(.tabNext))
        XCTAssertEqual(model.highlighted, all.last?.id)
        model.highlighted = all[0].id
        XCTAssertTrue(model.perform(.previous))
        XCTAssertEqual(model.highlighted, all[0].id, "stays on the first")

        // Sideways goes to the next day that has events, to the one nearest in time of day.
        let play = try event("School play"), cal = Calendar.current
        model.highlighted = play.id
        XCTAssertTrue(model.perform(.laterDay))
        let right = try XCTUnwrap(model.highlightedEvent)
        XCTAssertEqual(cal.days(from: cal.startOfDay(for: play.start), to: cal.startOfDay(for: right.start)), 1)
        XCTAssertEqual(right.title, "Yoga", "6 PM is nearer the play than the morning stand-up")
        XCTAssertTrue(model.perform(.earlierDay))
        XCTAssertEqual(model.highlighted, play.id)

        // At the edge there is nowhere to go, and the arrow is left to turn the page.
        model.highlighted = all.last?.id
        XCTAssertFalse(model.perform(.laterDay))
        XCTAssertEqual(model.highlighted, all.last?.id)

        // Events in a calendar that is switched off aren't stopped at.
        model.events.hidden = ["work"]
        XCTAssertFalse(model.selectable.contains { $0.calendarID == "work" })
        model.events.hidden = []

        // The year view shows no events.
        model.mode = .year
        model.modeChanged()
        XCTAssertTrue(model.selectable.isEmpty)
        XCTAssertFalse(model.perform(.next))
    }

    func testKeysActOnTheSelectedEvent() throws {
        typealias Key = AppModel.EventKey
        XCTAssertEqual(Key(command: true, plain: false, character: "x", keyCode: 7), .cut)
        XCTAssertEqual(Key(command: true, plain: false, character: "c", keyCode: 8), .copy)
        XCTAssertEqual(Key(command: true, plain: false, character: "v", keyCode: 9), .paste)
        XCTAssertEqual(Key(command: true, plain: false, character: "d", keyCode: 2), .duplicate)
        XCTAssertEqual(Key(command: false, plain: true, character: "\u{7F}", keyCode: 51), .delete)
        XCTAssertEqual(Key(command: false, plain: true, character: "\u{F728}", keyCode: 117), .delete)
        XCTAssertNil(Key(command: false, plain: true, character: "c", keyCode: 8), "a letter on its own")
        XCTAssertNil(Key(command: false, plain: false, character: "c", keyCode: 8), "with other modifiers")
        XCTAssertNil(Key(command: true, plain: false, character: "\u{7F}", keyCode: 51), "⌘Delete")

        let e = try event("School play")
        func plays() -> [CalEvent] { model.events.events.filter { $0.title == "School play" } }

        // Nothing selected: nothing happens, and the key is passed on.
        for key in [Key.cut, .copy, .paste, .duplicate, .delete] { XCTAssertFalse(model.perform(key)) }
        XCTAssertNil(model.clipboard)
        XCTAssertNil(model.pendingChange)
        XCTAssertEqual(plays().count, 1)

        model.highlighted = e.id
        XCTAssertTrue(model.perform(.duplicate))
        XCTAssertEqual(plays().count, 2)

        XCTAssertTrue(model.perform(.copy))
        XCTAssertEqual(model.clipboard?.title, "School play")
        XCTAssertTrue(model.perform(.paste))
        XCTAssertEqual(plays().count, 3)
        XCTAssertTrue(plays().allSatisfy { $0.start == e.start }, "pasted on the selected event's day")

        // With nothing selected, paste lands on the day being viewed.
        model.highlighted = nil
        model.go(to: cal.adding(days: 3, to: e.start))
        XCTAssertTrue(model.perform(.paste))
        XCTAssertEqual(plays().filter { cal.isDate($0.start, inSameDayAs: model.date) }.count, 1)

        // Delete asks first, as the menu item does.
        model.highlighted = e.id
        XCTAssertTrue(model.perform(.delete))
        try XCTUnwrap(model.pendingChange).apply(.thisEvent)
        XCTAssertFalse(has(e))
        XCTAssertFalse(model.perform(.copy), "the selected event is gone")
    }

    func testKeysLeaveReadOnlyEventsAlone() throws {
        let holiday = try XCTUnwrap(model.events.events.first { !$0.editable })
        model.highlighted = holiday.id
        XCTAssertFalse(model.perform(.cut))
        XCTAssertFalse(model.perform(.delete))
        XCTAssertNil(model.pendingChange)
        XCTAssertTrue(model.perform(.copy))
        XCTAssertEqual(model.clipboard?.title, holiday.title)
    }

    func testCopyFromReadOnlyCalendarPastesIntoAWritableOne() throws {
        let holiday = try XCTUnwrap(model.events.events.first { !$0.editable })
        model.cut(holiday)
        XCTAssertNil(model.clipboard, "read-only events can't be cut")
        model.copy(holiday)
        model.paste(on: holiday.start)
        let copy = try XCTUnwrap(model.events.events.first { $0.title == holiday.title && $0.id != holiday.id })
        XCTAssertTrue(copy.editable)
        XCTAssertEqual(copy.isAllDay, holiday.isAllDay)
        XCTAssertEqual(cal.startOfDay(for: copy.start), cal.startOfDay(for: holiday.start))
    }

    func testChangesToEventsWithGuestsNeedConfirming() throws {
        let mine = try event("Planning")
        model.move(mine, days: 1, startMinutes: 0, endMinutes: 0, undo: nil)
        XCTAssertEqual(try event("Planning").start, mine.start, "nothing moves before confirmation")
        let pending = try XCTUnwrap(model.pendingChange)
        XCTAssertFalse(pending.isDelete)
        XCTAssertNotNil(pending.message)
        pending.apply(.thisEvent)
        XCTAssertTrue(model.events.events.contains { $0.id == mine.id && $0.start == cal.shift(mine.start, days: 1, minutes: 0) })
        XCTAssertEqual(model.events.events.first { $0.id == mine.id }?.guests, .invitedByMe)

        model.delete(try event("Design review"))
        XCTAssertTrue(try XCTUnwrap(model.pendingChange?.message).contains("decline"))
        model.delete(try event("Dentist"))
        XCTAssertNil(try XCTUnwrap(model.pendingChange).message, "no guests, no warning")
    }

    func testEditorSavesOnlyAfterItCloses() throws {
        var d = EventDraft(try event("Dentist"))
        d.title = "Dentist, moved"
        model.finish(d)
        XCTAssertNil(model.draft)
        XCTAssertFalse(model.events.events.contains { $0.title == d.title })
        model.editorClosed()
        XCTAssertTrue(model.events.events.contains { $0.title == d.title })
        model.pendingChange = nil
        model.editorClosed()      // cancelling a later edit must not save again
        XCTAssertNil(model.pendingChange)
    }

    func testEventIcons() throws {
        XCTAssertEqual(try event("Christmas Day").symbol, "star.circle.fill")
        XCTAssertEqual(try event("Sam’s Birthday").symbol, "gift.circle.fill")
        XCTAssertEqual(try event("Portland trip").symbol, "calendar.circle.fill")
        XCTAssertNil(try event("Dentist").symbol)
        XCTAssertTrue(CalEvent.isHolidayCalendar(title: "Holidays in United States", writable: false))
        XCTAssertFalse(CalEvent.isHolidayCalendar(title: "Holiday plans", writable: true))
    }

    func testEndingSearchClearsAndCollapses() {
        model.isSearching = true
        model.searchText = "dentist"
        model.endSearch()
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.searchText, "")
    }

    func testSearchReachesFurtherInPieces() {
        let now = Date.now, year: TimeInterval = 366 * 86_400
        XCTAssertEqual(EventStore.searchWindows(around: now, years: 1), [EventStore.searchRange(around: now, years: 1)])
        for years in EventStore.searchYears {
            let range = EventStore.searchRange(around: now, years: years)
            let windows = EventStore.searchWindows(around: now, years: years)
            XCTAssertEqual(windows.first?.start, range.start)
            XCTAssertEqual(windows.last?.end, range.end)
            XCTAssertEqual(range.duration, 2 * TimeInterval(years) * year, accuracy: 1)
            for (a, b) in zip(windows, windows.dropFirst()) { XCTAssertEqual(a.end, b.start, "no gaps, no overlaps") }
            // EventKit cuts a request of more than four years short.
            XCTAssertTrue(windows.allSatisfy { $0.duration > 0 && $0.duration <= 2 * year + 1 })
        }
        XCTAssertEqual(EventStore.searchYears, EventStore.searchYears.sorted())

        // Looking further finds at least what was found before, each event once.
        let near = model.events.search("stand", around: now), far = model.events.search("stand", around: now, years: 10)
        XCTAssertFalse(near.isEmpty)
        XCTAssertEqual(Set(far.map(\.id)).count, far.count)
        XCTAssertTrue(Set(near.map(\.id)).isSubset(of: Set(far.map(\.id))))
        XCTAssertEqual(far.map(\.start), far.map(\.start).sorted())
    }

    func testSearch() {
        XCTAssertFalse(model.events.search("dentist", around: .now).isEmpty)
        XCTAssertTrue(model.events.search("zebra", around: .now).isEmpty)
    }
}
