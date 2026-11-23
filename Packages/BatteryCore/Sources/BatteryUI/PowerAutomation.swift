import BatteryCore
import EventKit
import Foundation

public enum KeyboardOnBattery: String, CaseIterable, Identifiable, Sendable {
    case leave, off, dim
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .leave: "Leave to macOS"
        case .off: "Turn off"
        case .dim: "Dim after 10 s idle"
        }
    }
}

/// Changes the keyboard backlight when you unplug and puts it back when you
/// plug in. Acts only on the transition, so changing it by hand still sticks.
@MainActor
final class KeyboardAutomation {
    static let shared = KeyboardAutomation()
    static let key = "keyboardOnBattery"

    private var wasOnBattery: Bool?
    private var saved: KeyboardBacklight.State?

    func update(onBattery: Bool, allowed: Bool) {
        defer { wasOnBattery = onBattery }
        guard let was = wasOnBattery, was != onBattery else { return }
        let kb = KeyboardBacklight.shared
        guard kb.isAvailable else { return }
        if onBattery {
            let mode = KeyboardOnBattery(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .leave
            guard allowed, mode != .leave, let now = kb.read() else { return }
            saved = now
            switch mode {
            case .off: kb.setBrightness(0)
            case .dim: kb.setIdleDim(seconds: 10)
            case .leave: break
            }
        } else if let s = saved {
            saved = nil
            if s.brightness > 0, (kb.read()?.brightness ?? 0) == 0 { kb.setBrightness(s.brightness) }
            kb.setIdleDim(seconds: s.idleDimSeconds)
        }
    }
}

/// Reads the next day of calendar events, only after the user turns the
/// feature on (which is when macOS asks for Calendar access).
@MainActor
public final class CalendarReader {
    public static let shared = CalendarReader()
    public static let key = "calendarAdvice"

    private let store = EKEventStore()
    private var cached: (at: Date, events: [CalendarEvent])?

    public var enabled: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    public var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Asks macOS for access. Returns whether it was granted.
    public func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// Events in the next 18 hours, refreshed at most every 15 minutes.
    func upcoming(now: Date = Date()) -> [CalendarEvent] {
        guard enabled, authorized else { return [] }
        if let c = cached, now.timeIntervalSince(c.at) < 900 { return c.events }
        let pred = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(18 * 3600), calendars: nil)
        let events = store.events(matching: pred).prefix(40).map {
            CalendarEvent(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate,
                          location: $0.location, allDay: $0.isAllDay)
        }
        cached = (now, Array(events))
        return Array(events)
    }
}
