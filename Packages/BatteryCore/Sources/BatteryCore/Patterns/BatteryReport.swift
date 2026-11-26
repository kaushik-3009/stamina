import Foundation

public struct HourDetail: Sendable, Equatable {
    public var start: Date
    public var minutes: Int
    public var batteryMinutes: Int
    public var chargingMinutes: Int
    public var avgPercent: Double
    public var minPercent: Int
    public var maxPercent: Int
    public var dischargeWh: Double
    public var brightness: Double?
    /// Energy the whole Mac used this hour, from the battery or the charger.
    public var systemWh: Double
    public init(start: Date, minutes: Int, batteryMinutes: Int, chargingMinutes: Int, avgPercent: Double,
                minPercent: Int, maxPercent: Int, dischargeWh: Double, brightness: Double?, systemWh: Double = 0) {
        self.start = start; self.minutes = minutes; self.batteryMinutes = batteryMinutes
        self.chargingMinutes = chargingMinutes; self.avgPercent = avgPercent; self.minPercent = minPercent
        self.maxPercent = maxPercent; self.dischargeWh = dischargeWh; self.brightness = brightness
        self.systemWh = systemWh
    }
    public var pluggedMinutes: Int { max(0, minutes - batteryMinutes) }
}

/// Long-range picture of how this Mac's battery is used and charged.
/// Built from the last two weeks of hourly history.
public struct BatteryReport: Sendable, Equatable {
    public struct AppShare: Sendable, Equatable {
        public var name: String
        public var share: Double          // 0–1 of measured app energy
        public var wattsOnAverage: Double
        public init(name: String, share: Double, wattsOnAverage: Double) {
            self.name = name; self.share = share; self.wattsOnAverage = wattsOnAverage
        }
    }

    public var days: Double                     // days of data covered
    public var batteryHoursPerDay: Double
    public var avgDrainWatts: Double?           // while on battery
    public var hoursPerCharge: Double?          // full battery ÷ typical drain
    public var cyclesPerWeek: Double?
    /// Average on-battery drain per hour of the week (Monday 00:00 = 0), nil = no data.
    public var heatmap: [Double?]
    /// Share of days the Mac was charging during each hour of the day (0–23).
    public var chargingByHour: [Double]
    /// Share of days the Mac was on battery during each hour of the day (0–23).
    public var batteryByHour: [Double]
    public var highChargeHoursPerWeek: Double   // plugged in at ≥ 95 %
    public var deepDischargeDays: Int           // days that went below 20 %
    public var displayShare: Double?            // of on-battery energy
    public var avgBrightnessOnBattery: Double?
    public var topApps: [AppShare]
    public var health: [HealthPoint]
    public var dailyBatteryWh: [(day: Date, wh: Double)]
    /// Recent charging sessions, newest first (hour resolution).
    public var chargeSessions: [ChargeSession] = []

    public static func == (a: Self, b: Self) -> Bool {
        a.days == b.days && a.heatmap == b.heatmap && a.topApps == b.topApps && a.health == b.health
            && a.highChargeHoursPerWeek == b.highChargeHoursPerWeek && a.deepDischargeDays == b.deepDischargeDays
    }

    /// Busiest stretch of the week, e.g. "Weekdays 2 PM–5 PM".
    public var heaviestSlot: (label: String, watts: Double)? {
        let cells = heatmap.enumerated().compactMap { i, w in w.map { (i, $0) } }
        guard cells.count >= 12, let top = cells.max(by: { $0.1 < $1.1 }) else { return nil }
        let hour = top.0 % 24, day = top.0 / 24
        // Is the same hour heavy on most weekdays?
        let weekdays = (0..<5).compactMap { heatmap[$0 * 24 + hour] }
        let avg = cells.map(\.1).reduce(0, +) / Double(cells.count)
        let weekdayHeavy = weekdays.count >= 3 && weekdays.filter { $0 > avg * 1.3 }.count >= 3
        let names = ["Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays", "Sundays"]
        let when = weekdayHeavy ? "Weekdays" : names[day]
        return ("\(when) around \(Self.hourName(hour))", top.1)
    }

    static func hourName(_ h: Int) -> String {
        h == 0 ? "midnight" : h == 12 ? "noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM"
    }
}

public struct ChargeSession: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var from: Int
    public var to: Int
    public var minutes: Int
    public init(start: Date, end: Date, from: Int, to: Int, minutes: Int) {
        self.start = start; self.end = end; self.from = from; self.to = to; self.minutes = minutes
    }
}

public enum ReportBuilder {
    /// Groups hours with charging into sessions (a one-hour gap still counts as the same session).
    public static func sessions(_ hours: [HourDetail], limit: Int = 8) -> [ChargeSession] {
        var out: [ChargeSession] = []
        var cur: ChargeSession?
        var lastChargeHour: Date?
        for h in hours.sorted(by: { $0.start < $1.start }) {
            if h.chargingMinutes > 0 {
                if var c = cur, let last = lastChargeHour, h.start.timeIntervalSince(last) <= 2 * 3600 {
                    c.end = h.start.addingTimeInterval(Double(h.minutes) * 60)
                    c.to = max(c.to, h.maxPercent); c.minutes += h.chargingMinutes
                    cur = c
                } else {
                    if let c = cur { out.append(c) }
                    cur = ChargeSession(start: h.start, end: h.start.addingTimeInterval(Double(h.minutes) * 60),
                                        from: h.minPercent, to: h.maxPercent, minutes: h.chargingMinutes)
                }
                lastChargeHour = h.start
            }
        }
        if let c = cur { out.append(c) }
        return Array(out.filter { $0.to > $0.from && $0.minutes >= 10 }.reversed().prefix(limit))
    }

    /// Monday 00:00 = 0 … Sunday 23:00 = 167.
    static func slot(_ d: Date, _ cal: Calendar) -> Int {
        let wd = cal.component(.weekday, from: d)       // 1 = Sunday
        return ((wd + 5) % 7) * 24 + cal.component(.hour, from: d)
    }

    public static func build(hours: [HourDetail], apps: [AppTotal], health: [HealthPoint], fullWh: Double?,
                             now: Date = Date(), calendar cal: Calendar = .current) -> BatteryReport? {
        let hours = hours.filter { $0.minutes > 0 }
        guard let first = hours.first?.start else { return nil }
        let days = max(1, now.timeIntervalSince(first) / 86_400)
        let dayCount = Set(hours.map { cal.startOfDay(for: $0.start) }).count

        let batMin = hours.reduce(0) { $0 + $1.batteryMinutes }
        let wh = hours.reduce(0) { $0 + $1.dischargeWh }
        let drain = batMin >= 60 ? wh / (Double(batMin) / 60) : nil

        // Heatmap: average watts per slot over the weeks seen.
        var slotWh = [Double](repeating: 0, count: 168), slotMin = [Int](repeating: 0, count: 168)
        var charging = [Int](repeating: 0, count: 24), onBattery = [Int](repeating: 0, count: 24)
        var highMinutes = 0
        var deepDays = Set<Date>()
        var brightSum = 0.0, brightMin = 0
        var displayWh = 0.0
        var daily: [Date: Double] = [:]
        for h in hours {
            let s = slot(h.start, cal), hod = cal.component(.hour, from: h.start)
            slotWh[s] += h.dischargeWh; slotMin[s] += h.batteryMinutes
            if h.chargingMinutes >= 10 { charging[hod] += 1 }
            if h.batteryMinutes >= 10 { onBattery[hod] += 1 }
            if h.avgPercent >= 95 { highMinutes += h.pluggedMinutes }
            if h.minPercent > 0 && h.minPercent < 20 { deepDays.insert(cal.startOfDay(for: h.start)) }
            if let b = h.brightness, h.batteryMinutes > 0 {
                brightSum += b * Double(h.batteryMinutes); brightMin += h.batteryMinutes
                displayWh += InsightEngine.displayWatts(brightness: b, lidClosed: false) * Double(h.batteryMinutes) / 60
            }
            daily[cal.startOfDay(for: h.start), default: 0] += h.dischargeWh
        }
        let heatmap: [Double?] = (0..<168).map { slotMin[$0] >= 20 ? slotWh[$0] / (Double(slotMin[$0]) / 60) : nil }

        let totalJ = apps.reduce(0) { $0 + $1.joules }
        let span = days * 86_400
        let topApps = apps.prefix(6).map {
            BatteryReport.AppShare(name: $0.app, share: totalJ > 0 ? $0.joules / totalJ : 0, wattsOnAverage: $0.joules / span)
        }

        return BatteryReport(
            days: days,
            batteryHoursPerDay: Double(batMin) / 60 / days,
            avgDrainWatts: drain,
            hoursPerCharge: zip(fullWh, drain).map { $0 / max($1, 0.5) },
            cyclesPerWeek: fullWh.flatMap { $0 > 1 && days >= 1 ? wh / $0 / days * 7 : nil },
            heatmap: heatmap,
            chargingByHour: charging.map { Double($0) / Double(max(dayCount, 1)) },
            batteryByHour: onBattery.map { Double($0) / Double(max(dayCount, 1)) },
            highChargeHoursPerWeek: Double(highMinutes) / 60 / days * 7,
            deepDischargeDays: deepDays.count,
            displayShare: wh > 0.5 && brightMin >= 60 ? min(0.9, displayWh / wh) : nil,
            avgBrightnessOnBattery: brightMin >= 60 ? brightSum / Double(brightMin) : nil,
            topApps: Array(topApps),
            health: health,
            dailyBatteryWh: daily.keys.sorted().map { ($0, daily[$0]!) },
            chargeSessions: sessions(hours))
    }
}

private func zip(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}
