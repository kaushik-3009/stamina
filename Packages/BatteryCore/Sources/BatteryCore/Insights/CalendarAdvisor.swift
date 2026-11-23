import Foundation

/// A calendar event, copied out of EventKit so the advice logic stays pure.
public struct CalendarEvent: Sendable, Equatable {
    public var title: String
    public var start: Date
    public var end: Date
    public var location: String?
    public var allDay: Bool
    public init(title: String, start: Date, end: Date, location: String? = nil, allDay: Bool = false) {
        self.title = title; self.start = start; self.end = end; self.location = location; self.allDay = allDay
    }
}

/// Suggests a full charge before a day away from the charger: a flight, a
/// trip, a conference, or a long event somewhere else.
public enum CalendarAdvisor {
    static let awayWords = ["flight", "fly ", "flying", "airport", "train", "trip", "travel", "conference",
                            "offsite", "off-site", "workshop", "hackathon", "summit", "retreat", "road trip",
                            "exam", "✈"]

    /// The first upcoming event that probably means hours away from a charger.
    public static func awayEvent(_ events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events
            .filter { $0.start > now.addingTimeInterval(30 * 60) && $0.start < now.addingTimeInterval(18 * 3600) }
            .sorted { $0.start < $1.start }
            .first { e in
                let t = " \(e.title.lowercased()) "
                if awayWords.contains(where: { t.contains($0) }) { return true }
                let hours = e.end.timeIntervalSince(e.start) / 3600
                let elsewhere = !(e.location ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                return !e.allDay && elsewhere && hours >= 3
            }
    }

    static func insight(_ i: InsightInput) -> Insight? {
        guard let b = i.battery, let e = awayEvent(i.events, now: i.now) else { return nil }
        let when = e.start.formatted(Calendar.current.isDate(e.start, inSameDayAs: i.now)
                                     ? .dateTime.hour().minute() : .dateTime.weekday(.wide).hour().minute())
        let name = e.title.count > 40 ? String(e.title.prefix(38)) + "…" : e.title
        if i.limit < 100 {
            guard b.percent < 97 else { return nil }
            return Insight(id: "calendar-topup", severity: .tip, icon: "calendar.badge.clock",
                           title: "Charge to 100% before \(name)?",
                           detail: "It starts \(when). Stamina can charge past your \(i.limit)% limit until then, "
                               + "then go back to it.",
                           action: .topUp(target: 100, until: e.start))
        }
        guard b.percent < 80, !b.externalConnected else { return nil }
        return Insight(id: "calendar-charge", severity: .tip, icon: "calendar.badge.clock",
                       title: "Plug in before \(name)",
                       detail: "It starts \(when) and you're at \(b.percent)%.")
    }
}
