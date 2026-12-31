import Foundation

/// A link for joining a video call, found in an event.
public struct MeetingLink: Equatable, Sendable {
    /// "Zoom", "Google Meet" and so on.
    public let service: String
    public let url: URL
}

/// Finds web links in the free text of an event. Event text can come from anyone who
/// sends an invitation, so only http and https links are ever returned: nothing that
/// would hand the click to another kind of app.
public enum EventLinks {
    /// Made once: every event that is loaded is searched for a call link.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Web links in `text`, in order, with where each one is.
    public static func webLinks(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard text.contains("."), let detector else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let url = m.url, isWeb(url), let r = Range(m.range, in: text) else { return nil }
            return (r, url)
        }
    }

    /// `text` with its web links made clickable. Nothing else about the text changes.
    public static func linked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for (range, url) in webLinks(in: text) {
            guard let a = AttributedString.Index(range.lowerBound, within: out),
                  let b = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[a..<b].link = url
        }
        return out
    }

    /// The video call for an event, looking in its URL, then its location, then its notes.
    public static func meeting(url: URL?, location: String, notes: String) -> MeetingLink? {
        let candidates = [url].compactMap { $0 }.filter(isWeb)
            + webLinks(in: location).map(\.url) + webLinks(in: notes).map(\.url)
        for u in candidates {
            if let s = service(for: u) { return MeetingLink(service: s, url: u) }
        }
        return nil
    }

    static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && !(url.host ?? "").isEmpty
    }

    /// The service a link joins a call on, going by its host (and, where a service's
    /// invitations carry other links too, its path).
    static func service(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()
        // The host itself or a subdomain of it: "zoom.us.example.com" is not Zoom.
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

        if on("zoom.us") || on("zoomgov.com") || on("zoom.com") {
            // Invitations also link to dial-in numbers and help pages.
            return ["/j/", "/my/", "/w/", "/wc/", "/s/"].contains { path.hasPrefix($0) } ? "Zoom" : nil
        }
        if host == "meet.google.com" { return path.count > 1 ? "Google Meet" : nil }
        if on("teams.microsoft.com") || on("teams.live.com") || on("teams.microsoft.us") {
            return path.contains("/meetup-join/") || path.hasPrefix("/meet/") ? "Microsoft Teams" : nil
        }
        if on("webex.com") { return path.count > 1 ? "Webex" : nil }
        if host == "facetime.apple.com" { return path.hasPrefix("/join") ? "FaceTime" : nil }
        if on("whereby.com") { return path.count > 1 ? "Whereby" : nil }
        if host == "meet.jit.si" { return path.count > 1 ? "Jitsi" : nil }
        if on("gotomeeting.com") || host == "meet.goto.com" { return path.count > 1 ? "GoTo" : nil }
        if host == "chime.aws" { return path.count > 1 ? "Amazon Chime" : nil }
        if host == "app.slack.com" { return path.hasPrefix("/huddle/") ? "Slack" : nil }
        return nil
    }
}
