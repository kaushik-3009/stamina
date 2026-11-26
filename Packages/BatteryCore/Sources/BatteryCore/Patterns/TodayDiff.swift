import Foundation

/// "What's different today": today's use compared with the previous week,
/// normalised per hour the Mac was awake so a half-finished day compares fairly.
public struct TodayDiff: Sendable, Equatable {
    public enum Direction: Sendable, Equatable { case more, less, new }

    public struct Line: Sendable, Equatable, Identifiable {
        public var id: String
        public var icon: String          // SF Symbol
        public var title: String
        public var detail: String
        public var direction: Direction
        /// Extra watts vs usual (negative = saving). Used for ordering.
        public var watts: Double
        public init(id: String, icon: String, title: String, detail: String, direction: Direction, watts: Double) {
            self.id = id; self.icon = icon; self.title = title; self.detail = detail
            self.direction = direction; self.watts = watts
        }
    }

    /// Average draw on battery today and on a usual day (W).
    public var todayWatts: Double?
    public var usualWatts: Double?
    /// What the whole Mac drew per awake hour, on the charger or battery (W).
    public var todayMacWatts: Double?
    public var usualMacWatts: Double?
    /// The headline: e.g. "Draining 35% faster than usual".
    public var headline: String
    public var lines: [Line]

    public init(todayWatts: Double?, usualWatts: Double?, headline: String, lines: [Line]) {
        self.todayWatts = todayWatts; self.usualWatts = usualWatts; self.headline = headline; self.lines = lines
    }

    /// For the widget and digest: "Draining 20% faster" or "Working 30% harder".
    public var isTypical: Bool { headline == "A typical day so far" }
}

public enum TodayDiffBuilder {
    public struct Input: Sendable {
        public var todayHours: [HourDetail] = []
        public var baselineHours: [HourDetail] = []
        public var todayApps: [AppTotal] = []
        public var baselineApps: [AppTotal] = []
        public var lastSleep: SleepSession?
        public var earlierSleeps: [SleepSession] = []
        /// Days of history; nothing is compared until there's a full week.
        public var historyDays: Double = 0
        public init() {}
    }

    /// nil until there is enough of today and of the past week to compare.
    public static func build(_ i: Input) -> TodayDiff? {
        let todayMin = i.todayHours.reduce(0) { $0 + $1.minutes }
        let baseMin = i.baselineHours.reduce(0) { $0 + $1.minutes }
        guard i.historyDays >= InsightEngine.weekOfHistory, todayMin >= 45, baseMin >= 6 * 60 else { return nil }

        var lines: [TodayDiff.Line] = []

        // Drain on battery.
        let todayW = batteryWatts(i.todayHours, minMinutes: 20)
        let usualW = batteryWatts(i.baselineHours, minMinutes: 120)
        let todayMac = macWatts(i.todayHours, minMinutes: 45)
        let usualMac = macWatts(i.baselineHours, minMinutes: 6 * 60)

        // Screen brightness (weighted by minutes).
        if let tb = brightness(i.todayHours), let ub = brightness(i.baselineHours), abs(tb - ub) >= 0.15 {
            let dw = InsightEngine.displayWatts(brightness: tb, lidClosed: false)
                - InsightEngine.displayWatts(brightness: ub, lidClosed: false)
            let up = tb > ub
            lines.append(.init(id: "brightness", icon: up ? "sun.max.fill" : "sun.min",
                               title: up ? "Screen brighter than usual" : "Screen dimmer than usual",
                               detail: "\(pct(tb)) on average vs \(pct(ub)), about \(watts(abs(dw))) \(up ? "more" : "less").",
                               direction: up ? .more : .less, watts: dw))
        }

        // Apps: average watts while the Mac was awake.
        let todaySec = Double(todayMin) * 60, baseSec = Double(baseMin) * 60
        let base = Dictionary(i.baselineApps.map { ($0.app, $0.joules / baseSec) }, uniquingKeysWith: +)
        for t in i.todayApps {
            let tw = t.joules / todaySec
            guard tw >= 0.25 else { continue }
            if let bw = base[t.app], bw >= 0.05 {
                if tw >= bw * 1.8, tw - bw >= 0.25 {
                    lines.append(.init(id: "app-\(t.app)", icon: "arrow.up.right", title: "\(SystemTasks.displayName(t.app)) is working harder",
                                       detail: "\(watts(tw)) on average today vs \(watts(bw)) usually.",
                                       direction: .more, watts: tw - bw))
                }
            } else {
                lines.append(.init(id: "new-\(t.app)", icon: "sparkle", title: "\(SystemTasks.displayName(t.app)) is new today",
                                   detail: "Averaging \(watts(tw)). It barely ran in the past week.",
                                   direction: .new, watts: tw))
            }
        }
        // Apps that usually cost a lot and are quiet today.
        let today = Dictionary(i.todayApps.map { ($0.app, $0.joules / todaySec) }, uniquingKeysWith: +)
        for (app, bw) in base where bw >= 0.5 && (today[app] ?? 0) <= bw * 0.4 {
            lines.append(.init(id: "quiet-\(app)", icon: "arrow.down.right", title: "\(SystemTasks.displayName(app)) is quieter than usual",
                               detail: "\(watts(today[app] ?? 0)) today vs \(watts(bw)) usually.",
                               direction: .less, watts: (today[app] ?? 0) - bw))
        }

        // Last night's sleep.
        if let s = i.lastSleep, let rate = sleepRate(s) {
            let usual = i.earlierSleeps.compactMap(sleepRate)
            if usual.count >= 2 {
                let u = usual.sorted()[usual.count / 2]
                if rate >= max(u * 2, u + 0.5) {
                    lines.append(.init(id: "sleep", icon: "moon.zzz", title: "Lost more charge asleep",
                                       detail: "\(String(format: "%.1f", rate))% an hour last sleep vs \(String(format: "%.1f", u))% usually."
                                           + (s.darkWakes >= 3 && s.wakeCause != nil
                                              ? " Woke \(s.darkWakes) times, mostly for \(s.wakeScheduler ?? s.wakeCause!)."
                                              : s.wakeReason.map { " Woken by \($0)." } ?? ""),
                                       direction: .more, watts: 0.3))
                }
            }
        }

        lines.sort { abs($0.watts) > abs($1.watts) }
        lines = Array(lines.prefix(5))

        let headline: String
        if let t = todayW, let u = usualW, u > 0.3 {
            let r = t / u
            if r >= 1.15 { headline = "Draining \(Int(((r - 1) * 100).rounded()))% faster than usual" }
            else if r <= 0.87 { headline = "Draining \(Int(((1 - r) * 100).rounded()))% slower than usual" }
            else { headline = "A typical day so far" }
        } else if let t = todayMac, let u = usualMac, u > 1 {
            // Mostly on the charger: compare what the Mac itself draws.
            let r = t / u
            if r >= 1.2 { headline = "Working \(Int(((r - 1) * 100).rounded()))% harder than usual" }
            else if r <= 0.83 { headline = "Working \(Int(((1 - r) * 100).rounded()))% lighter than usual" }
            else { headline = "A typical day so far" }
        } else {
            headline = lines.isEmpty ? "A typical day so far" : "Today so far"
        }
        var diff = TodayDiff(todayWatts: todayW, usualWatts: usualW, headline: headline, lines: lines)
        diff.todayMacWatts = todayMac
        diff.usualMacWatts = usualMac
        return diff
    }

    static func batteryWatts(_ hours: [HourDetail], minMinutes: Int) -> Double? {
        let mins = hours.reduce(0) { $0 + $1.batteryMinutes }
        guard mins >= minMinutes else { return nil }
        return hours.reduce(0) { $0 + $1.dischargeWh } / (Double(mins) / 60)
    }

    /// Average power of the whole Mac while awake, plugged in or not.
    public static func macWatts(_ hours: [HourDetail], minMinutes: Int) -> Double? {
        let rated = hours.filter { $0.systemWh > 0 }
        let mins = rated.reduce(0) { $0 + $1.minutes }
        guard mins >= minMinutes else { return nil }
        return rated.reduce(0) { $0 + $1.systemWh } / (Double(mins) / 60)
    }

    static func brightness(_ hours: [HourDetail]) -> Double? {
        let rated = hours.compactMap { h in h.brightness.map { ($0, Double(h.minutes)) } }
        let w = rated.reduce(0) { $0 + $1.1 }
        guard w >= 30 else { return nil }
        return rated.reduce(0) { $0 + $1.0 * $1.1 } / w
    }

    /// Percent lost per hour of an unplugged sleep of at least 2 h.
    static func sleepRate(_ s: SleepSession) -> Double? {
        let h = s.end.timeIntervalSince(s.start) / 3600
        guard !s.pluggedIn, h >= 2 else { return nil }
        return Double(max(0, s.percentStart - s.percentEnd)) / h
    }

    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func watts(_ w: Double) -> String { String(format: w < 10 ? "%.1f W" : "%.0f W", w) }
}
