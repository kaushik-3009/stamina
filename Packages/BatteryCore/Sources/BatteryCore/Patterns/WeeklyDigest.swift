import Foundation

/// A week in one glance: energy used, the biggest app, the limit at work and
/// battery health. Only after a full week of history.
public struct WeeklyDigest: Sendable, Equatable {
    public struct App: Sendable, Equatable {
        public var name: String
        public var share: Double      // of measured app energy this week
        public init(name: String, share: Double) { self.name = name; self.share = share }
    }

    public var weekEnding: Date
    /// Energy used on battery (Wh) and that in full charges.
    public var batteryWh: Double
    public var charges: Double?
    public var batteryHours: Double
    /// Average draw on battery (W).
    public var drainWatts: Double?
    /// Battery use vs the week before (+0.2 = 20% more); needs two weeks.
    public var change: Double?
    public var topApps: [App]
    public var savings: LimitSavings?
    public var healthNow: Double?
    public var healthChange: Double?   // percentage points over the week
    public var lowDays: Int            // days that went below 20%
    /// Energy the whole Mac used, from the charger or battery (Wh), hours awake
    /// on the charger, and the change in Mac energy vs the week before.
    public var macWh: Double = 0
    public var pluggedHours: Double = 0
    public var macChange: Double?

    public init(weekEnding: Date, batteryWh: Double, charges: Double?, batteryHours: Double, drainWatts: Double?,
                change: Double?, topApps: [App], savings: LimitSavings?, healthNow: Double?, healthChange: Double?,
                lowDays: Int) {
        self.weekEnding = weekEnding; self.batteryWh = batteryWh; self.charges = charges
        self.batteryHours = batteryHours; self.drainWatts = drainWatts; self.change = change
        self.topApps = topApps; self.savings = savings; self.healthNow = healthNow
        self.healthChange = healthChange; self.lowDays = lowDays
    }

    /// One sentence for the top of the card or the notification title.
    public var headline: String {
        if let c = charges, c >= 0.1 {
            let used = c >= 1.5 ? String(format: "%.1f full charges", c) : "\(Int((c * 100).rounded()))% of a charge"
            return "You used \(used) on battery this week"
        }
        if macWh >= 1 {
            return "Your Mac used \(Int(macWh.rounded())) Wh this week, mostly on the charger"
        }
        return "A week mostly on the charger"
    }

    /// Short lines, most useful first.
    public var lines: [String] {
        var out: [String] = []
        if let c = change, abs(c) >= 0.1 {
            out.append(c > 0 ? "\(Int((c * 100).rounded()))% more battery use than last week"
                             : "\(Int((-c * 100).rounded()))% less battery use than last week")
        } else if let c = macChange, abs(c) >= 0.15 {
            out.append(c > 0 ? "Your Mac used \(Int((c * 100).rounded()))% more energy than last week"
                             : "Your Mac used \(Int((-c * 100).rounded()))% less energy than last week")
        }
        if pluggedHours >= 1, batteryHours >= 1 {
            out.append("\(Int(pluggedHours.rounded())) h on the charger, \(Int(batteryHours.rounded())) h on battery")
        }
        if let a = topApps.first, a.share >= 0.1 {
            out.append("\(SystemTasks.displayName(a.name)) used the most power (\(Int((a.share * 100).rounded()))%)")
        }
        if let s = savings, s.heldHours >= 1 {
            out.append("Held below full on the charger for \(Int(s.heldHours.rounded())) h")
        }
        if let h = healthNow {
            var t = "Health \(Int((h * 100).rounded()))%"
            if let d = healthChange, abs(d) >= 0.5 { t += String(format: d < 0 ? " (%.0f this week)" : " (+%.0f this week)", d) }
            out.append(t)
        }
        if lowDays >= 2 { out.append("Went below 20% on \(lowDays) days") }
        return out
    }
}

public enum WeeklyDigestBuilder {
    public struct Input: Sendable {
        /// Hourly history covering at least the last 14 days if available.
        public var hours: [HourDetail] = []
        public var apps: [AppTotal] = []          // this week
        public var health: [HealthPoint] = []
        public var fullWh: Double?
        public var historyDays: Double = 0
        public var now = Date()
        public init() {}
    }

    public static func build(_ i: Input) -> WeeklyDigest? {
        guard i.historyDays >= 7 else { return nil }
        let weekAgo = i.now.addingTimeInterval(-7 * 86_400), twoWeeks = i.now.addingTimeInterval(-14 * 86_400)
        let week = i.hours.filter { $0.start >= weekAgo }
        let prev = i.hours.filter { $0.start >= twoWeeks && $0.start < weekAgo }
        guard !week.isEmpty else { return nil }

        let wh = week.reduce(0) { $0 + $1.dischargeWh }
        let batteryMin = week.reduce(0) { $0 + $1.batteryMinutes }
        let prevWh = prev.reduce(0) { $0 + $1.dischargeWh }
        let prevMin = prev.reduce(0) { $0 + $1.minutes }
        let change: Double? = i.historyDays >= 14 && prevMin >= 3 * 24 * 60 / 2 && prevWh > 5 ? wh / prevWh - 1 : nil

        let totalJ = i.apps.reduce(0) { $0 + $1.joules }
        let apps = totalJ > 0 ? i.apps.sorted { $0.joules > $1.joules }.prefix(3)
            .map { WeeklyDigest.App(name: $0.app, share: $0.joules / totalJ) } : []

        let health = i.health.sorted { $0.day < $1.day }
        let now = health.last?.health
        let before = health.last { $0.day <= weekAgo }?.health
        let lowDays = Set(week.filter { $0.minPercent < 20 }.map { Calendar.current.startOfDay(for: $0.start) }).count

        let macWh = week.reduce(0) { $0 + $1.systemWh }
        let prevMac = prev.reduce(0) { $0 + $1.systemWh }
        let macChange: Double? = i.historyDays >= 14 && prevMin >= 3 * 24 * 60 / 2 && prevMac > 20 ? macWh / prevMac - 1 : nil
        var digest = WeeklyDigest(
            weekEnding: i.now, batteryWh: wh,
            charges: i.fullWh.flatMap { $0 > 1 ? wh / $0 : nil },
            batteryHours: Double(batteryMin) / 60,
            drainWatts: batteryMin >= 60 ? wh / (Double(batteryMin) / 60) : nil,
            change: change, topApps: Array(apps),
            savings: LimitSavingsBuilder.build(hours: week, since: weekAgo, now: i.now),
            healthNow: now, healthChange: (now != nil && before != nil) ? (now! - before!) * 100 : nil,
            lowDays: lowDays)
        digest.macWh = macWh
        digest.pluggedHours = Double(week.reduce(0) { $0 + $1.pluggedMinutes }) / 60
        digest.macChange = macChange
        return digest
    }
}
