import Foundation

public enum Format {
    public static func minutes(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    /// Compact hours for ranges: "45 min", "3.5 h".
    public static func hours(_ m: Int) -> String {
        m < 60 ? "\(m) min" : String(format: m < 600 ? "%.1f h" : "%.0f h", Double(m) / 60)
    }

    public static func watts(_ w: Double?, digits: Int = 1) -> String {
        guard let w, w.isFinite else { return "—" }
        let a = abs(w)
        let floor = digits >= 2 ? 0.01 : 0.1
        if a > 0 && a < floor { return digits >= 2 ? "<0.01 W" : "<0.1 W" }
        return String(format: "%.\(digits)f W", a)
    }

    public static func percent(_ x: Double?, digits: Int = 0) -> String {
        guard let x else { return "—" }
        return String(format: "%.\(digits)f%%", x * 100)
    }

    public static func celsius(_ c: Double?) -> String {
        guard let c else { return "—" }
        return String(format: "%.1f °C", c)
    }

    /// The last 24 hours up to the newest point, so a "last 24 hours" chart
    /// always spans the full day even when the app hasn't been running all of it.
    public static func dayDomain(_ times: [Date]) -> ClosedRange<Date> {
        let end = max(times.max() ?? Date(), Date().addingTimeInterval(-60))
        return end.addingTimeInterval(-24 * 3600)...end
    }

    /// Whole hours divisible by `every`, kept clear of both ends so labels aren't clipped.
    public static func hourTicks(_ domain: ClosedRange<Date>, every: Int, calendar: Calendar = .current) -> [Date] {
        let margin: TimeInterval = Double(every) * 900   // a quarter of the spacing
        var out: [Date] = []
        guard var t = calendar.dateInterval(of: .hour, for: domain.lowerBound)?.end else { return out }
        while t <= domain.upperBound {
            if calendar.component(.hour, from: t) % every == 0,
               t.timeIntervalSince(domain.lowerBound) > margin, domain.upperBound.timeIntervalSince(t) > margin {
                out.append(t)
            }
            t = t.addingTimeInterval(3600)
        }
        return out
    }
}
