import Foundation

extension CalEvent {
    /// The event as a few lines of text, which is what Copy puts on the system
    /// clipboard: its title, when it is, where, its link and its notes.
    func text(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let when = DateIntervalFormatter()
        when.locale = locale
        when.timeZone = timeZone
        when.dateStyle = .full
        when.timeStyle = isAllDay ? .none : .short
        // An all-day event ends at the start of the day after its last one.
        var lines = [title, when.string(from: start, to: isAllDay ? lastInstant : end)]
        if !location.isEmpty { lines.append(location) }
        // Often the link is the location, or is in the notes: once is enough.
        if let link = url?.absoluteString, !location.contains(link), !notes.contains(link) { lines.append(link) }
        if !notes.isEmpty { lines += ["", notes] }
        return lines.joined(separator: "\n")
    }
}
