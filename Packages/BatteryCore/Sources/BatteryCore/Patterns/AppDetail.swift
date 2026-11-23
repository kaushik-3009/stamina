import Foundation

/// One app's last week: energy per day, how much of it came from the battery,
/// and when it's busiest. Built on demand when someone opens the app's page.
public struct AppDetail: Sendable, Equatable {
    public struct Day: Sendable, Equatable, Identifiable {
        public var id: Date { start }
        public var start: Date
        public var wh: Double
        public var batteryWh: Double
    }

    public var name: String
    public var days: [Day]
    public var totalWh: Double
    public var batteryWh: Double
    /// Hours in which the app used a noticeable amount of energy.
    public var activeHours: Int
    /// Average power during those hours.
    public var activeWatts: Double
    public var cpuHours: Double
    public var wakeupsPerHour: Double
    /// Share of all app energy over the same week.
    public var share: Double
    /// Hour of day (0–23) when it uses the most, if there's a clear one.
    public var busiestHour: Int?
    /// Energy by hour of day, for the small "when" chart.
    public var byHourOfDay: [Double]

    public var batteryShare: Double { totalWh > 0 ? batteryWh / totalWh : 0 }

    public static func build(name: String, hours: [AppHour], context: [HourDetail], allAppsJoules: Double,
                             now: Date = Date(), calendar: Calendar = .current) -> AppDetail {
        let today = calendar.startOfDay(for: now)
        let starts = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var whByDay: [Date: (Double, Double)] = [:]
        var byHour = [Double](repeating: 0, count: 24)
        let onBattery = Dictionary(context.map { ($0.start, $0.minutes > 0 ? Double($0.batteryMinutes) / Double($0.minutes) : 0) },
                                   uniquingKeysWith: { a, _ in a })
        var total = 0.0, battery = 0.0, cpu = 0.0, wakeups = 0, active = 0, activeJ = 0.0
        for h in hours {
            let wh = h.joules / 3600
            let bwh = wh * (onBattery[h.start] ?? 0)
            let day = calendar.startOfDay(for: h.start)
            let cur = whByDay[day] ?? (0, 0)
            whByDay[day] = (cur.0 + wh, cur.1 + bwh)
            byHour[calendar.component(.hour, from: h.start)] += wh
            total += wh; battery += bwh; cpu += h.cpuSeconds; wakeups += h.wakeups
            if h.joules >= 36 { active += 1; activeJ += h.joules }   // ≥ 0.01 Wh in the hour
        }
        let peak = byHour.enumerated().max { $0.element < $1.element }
        let busiest = peak.flatMap { p in total > 0 && p.element / total >= 0.12 ? p.offset : nil }
        return AppDetail(
            name: name,
            days: starts.map { d in Day(start: d, wh: whByDay[d]?.0 ?? 0, batteryWh: whByDay[d]?.1 ?? 0) },
            totalWh: total, batteryWh: battery, activeHours: active,
            activeWatts: active > 0 ? activeJ / Double(active) / 3600 : 0,
            cpuHours: cpu / 3600,
            wakeupsPerHour: hours.isEmpty ? 0 : Double(wakeups) / Double(max(1, hours.count)),
            share: allAppsJoules > 0 ? total * 3600 / allAppsJoules : 0,
            busiestHour: busiest, byHourOfDay: byHour)
    }
}
