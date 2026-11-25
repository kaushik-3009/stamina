import Foundation

/// What the charge limit did: time on the charger with the battery held below
/// full, and a rough estimate of the battery health that spares.
public struct LimitSavings: Sendable, Equatable {
    /// Days of history covered.
    public var days: Double
    /// Hours plugged in with the battery resting below full (the limit at work).
    public var heldHours: Double
    /// Hours plugged in sitting at (or near) 100%.
    public var fullHours: Double
    /// Average charge while held.
    public var heldPercent: Double
    /// Estimated battery health spared over the period, in percentage points.
    public var healthSaved: Double

    public init(days: Double, heldHours: Double, fullHours: Double, heldPercent: Double, healthSaved: Double) {
        self.days = days; self.heldHours = heldHours; self.fullHours = fullHours
        self.heldPercent = heldPercent; self.healthSaved = healthSaved
    }

    /// The same rate over a year, in percentage points of health.
    public var healthSavedPerYear: Double { days > 0 ? healthSaved / days * 365 : 0 }
    /// Share of plugged-in time kept off full.
    public var heldShare: Double {
        let t = heldHours + fullHours
        return t > 0 ? heldHours / t : 0
    }
}

public enum LimitSavingsBuilder {
    /// Health lost per year to calendar ageing while kept at a charge level, in
    /// percentage points. A rough fit to published lithium-ion storage tests at
    /// room temperature: about 4%/yr held full, about 2%/yr held near half.
    /// Good enough to show the size of the effect, not a precise forecast.
    public static func agingPerYear(atPercent p: Double) -> Double {
        let x = min(max(p, 40), 100)
        return 2.0 + (x - 40) / 60 * 2.0
    }

    /// nil until there's at least a day of history with some time on the charger.
    public static func build(hours: [HourDetail], since: Date, now: Date = Date()) -> LimitSavings? {
        let hours = hours.filter { $0.start >= since && $0.minutes > 0 }
        guard let first = hours.first?.start else { return nil }
        let days = max(1, now.timeIntervalSince(max(first, since)) / 86_400)
        var held = 0.0, full = 0.0, heldPctSum = 0.0
        for h in hours {
            let plugged = Double(h.pluggedMinutes)
            guard plugged >= 10 else { continue }
            // Mostly resting, not charging: the battery was being held.
            let resting = Double(h.chargingMinutes) <= plugged / 3
            if h.minPercent >= 97 {
                full += plugged / 60
            } else if resting, h.maxPercent <= 96, h.avgPercent >= 40 {
                held += plugged / 60
                heldPctSum += h.avgPercent * plugged / 60
            }
        }
        guard held + full >= 1 else { return nil }
        let heldPct = held > 0 ? heldPctSum / held : 100
        let saved = held / 8_760 * (agingPerYear(atPercent: 100) - agingPerYear(atPercent: heldPct))
        return LimitSavings(days: days, heldHours: held, fullHours: full, heldPercent: heldPct, healthSaved: saved)
    }
}
