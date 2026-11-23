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
}
