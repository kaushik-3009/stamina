import Foundation

/// Learns when the Mac usually comes off the charger, so a top-up to 100%
/// can be ready just before, with the limit kept the rest of the time.
public struct UnplugPattern: Sendable, Equatable {
    /// Calendar weekdays (1 = Sunday … 7 = Saturday).
    public var weekdays: Set<Int>
    /// Usual unplug time, minutes after midnight.
    public var minuteOfDay: Int
    /// "Ready by" time for the top-up: a little before the usual unplug.
    public var readyHour: Int
    public var readyMinute: Int

    /// "8:30 on weekdays".
    public var summary: String {
        let h = minuteOfDay / 60, m = minuteOfDay % 60
        let time = String(format: "%d:%02d", h, m)
        return "\(time) \(Self.days(weekdays))"
    }

    static func days(_ d: Set<Int>) -> String {
        if d == [2, 3, 4, 5, 6] { return "on weekdays" }
        if d == [1, 7] { return "at weekends" }
        if d.count == 7 { return "every day" }
        let names = Calendar(identifier: .gregorian).shortWeekdaySymbols
        return "on " + d.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: ", ")
    }

    /// Needs the first unplug of the day on at least 3 of the last 4 of a
    /// weekday, within 90 minutes of each other, and two such weekdays that agree.
    public static func learn(unplugs: [Date], now: Date = Date(), calendar: Calendar = .current) -> UnplugPattern? {
        let since = now.addingTimeInterval(-28 * 86_400)
        // First unplug of each day, after 5:00 (earlier ones are night-time noise).
        var firsts: [Date: Int] = [:]
        for u in unplugs where u >= since && u <= now {
            let c = calendar.dateComponents([.hour, .minute], from: u)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            guard m >= 5 * 60 else { continue }
            let day = calendar.startOfDay(for: u)
            if firsts[day].map({ m < $0 }) ?? true { firsts[day] = m }
        }
        var perWeekday: [Int: Int] = [:]   // weekday → median minute
        for wd in 1...7 {
            let mins = firsts.filter { calendar.component(.weekday, from: $0.key) == wd }.map(\.value).sorted()
            guard mins.count >= 3, let lo = mins.first, let hi = mins.last else { continue }
            // Allow one outlier if the other three agree.
            let tight = hi - lo <= 90 ? mins : (mins.count >= 4 && mins[mins.count - 2] - lo <= 90 ? Array(mins.dropLast())
                                               : mins.count >= 4 && hi - mins[1] <= 90 ? Array(mins.dropFirst()) : [])
            guard tight.count >= 3 else { continue }
            perWeekday[wd] = tight[tight.count / 2]
        }
        guard perWeekday.count >= 2 else { return nil }
        let all = perWeekday.values.sorted()
        let center = all[all.count / 2]
        let agree = perWeekday.filter { abs($0.value - center) <= 45 }
        guard agree.count >= 2 else { return nil }
        let mins = agree.values.sorted()
        let usual = mins[mins.count / 2]
        let rounded = usual / 5 * 5
        let ready = max(0, (mins.first! - 15) / 15 * 15)
        return UnplugPattern(weekdays: Set(agree.keys), minuteOfDay: rounded, readyHour: ready / 60, readyMinute: ready % 60)
    }
}
