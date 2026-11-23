import Foundation

/// What the user asked for. Persisted by the helper; sent by the app over XPC.
/// New fields decode with defaults so older config files keep working.
public struct ChargeConfig: Codable, Sendable, Equatable {
    /// Stop charging at this percent. 100 = no limit.
    public var limit: Int
    /// Sailing range: once at the limit, run from the battery until it drops
    /// this many percent, then charge again. Avoids constant micro-charging.
    public var sailRange: Int
    /// One-shot: run from the battery (while plugged in) down to this percent.
    public var dischargeTo: Int?
    public var led: LEDMode
    /// Pause charging while the battery is at or above this temperature (°C).
    public var heatLimit: Int?
    /// Charge to `target` ahead of a recurring time (e.g. weekdays 08:30).
    public var topUp: TopUp?
    /// Running calibration cycle, if any.
    public var calibration: Calibration?
    /// One-time raise of the limit (e.g. "charge to 100% for tomorrow").
    public var boost: Boost?
    /// Turn Low Power Mode on when on battery at or below this percent
    /// (100 = whenever on battery), and off again when plugged in.
    public var lowPowerAt: Int?
    /// Set when Stamina has turned on macOS's own Charge Limit at this percent
    /// (it holds the battery on the charger). The helper then stops cutting the
    /// charger once the battery is at or below it.
    public var nativeHold: Int?

    public enum LEDMode: String, Codable, Sendable, CaseIterable {
        case system      // macOS controls the MagSafe LED
        case off         // LED off
    }

    public struct TopUp: Codable, Sendable, Equatable {
        public var weekdays: Set<Int>    // Calendar weekday: 1 = Sunday … 7 = Saturday
        public var hour: Int
        public var minute: Int
        public var target: Int
        public init(weekdays: Set<Int>, hour: Int, minute: Int, target: Int = 100) {
            self.weekdays = weekdays; self.hour = hour; self.minute = minute; self.target = target
        }
        /// Start charging this long before the deadline.
        public static let lead: TimeInterval = 3 * 3600
        /// Keep the raised limit this long after the deadline.
        public static let grace: TimeInterval = 3600
    }

    public struct Boost: Codable, Sendable, Equatable {
        public var target: Int
        public var until: Date
        public init(target: Int, until: Date) { self.target = target; self.until = until }
        /// Longest a one-time boost may last.
        public static let maxDuration: TimeInterval = 48 * 3600
    }

    /// Discharge to 15%, charge to 100%, rest an hour so the gauge re-learns.
    public struct Calibration: Codable, Sendable, Equatable {
        public enum Phase: String, Codable, Sendable { case discharging, charging, resting }
        public var phase: Phase
        public var restUntil: Date?
        public init(phase: Phase = .discharging, restUntil: Date? = nil) { self.phase = phase; self.restUntil = restUntil }
        public static let dischargeTarget = 15
        public static let rest: TimeInterval = 3600
    }

    public static let `default` = ChargeConfig(limit: 100, sailRange: 5, dischargeTo: nil, led: .system)
    public static let limitRange = 20...100
    public static let sailRangeRange = 1...20
    public static let heatLimitRange = 30...50

    public init(limit: Int, sailRange: Int, dischargeTo: Int?, led: LEDMode,
                heatLimit: Int? = nil, topUp: TopUp? = nil, calibration: Calibration? = nil, boost: Boost? = nil) {
        self.limit = limit; self.sailRange = sailRange; self.dischargeTo = dischargeTo; self.led = led
        self.heatLimit = heatLimit; self.topUp = topUp; self.calibration = calibration; self.boost = boost
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        limit = try c.decode(Int.self, forKey: .limit)
        sailRange = try c.decodeIfPresent(Int.self, forKey: .sailRange) ?? 5
        dischargeTo = try c.decodeIfPresent(Int.self, forKey: .dischargeTo)
        led = try c.decodeIfPresent(LEDMode.self, forKey: .led) ?? .system
        heatLimit = try c.decodeIfPresent(Int.self, forKey: .heatLimit)
        topUp = try c.decodeIfPresent(TopUp.self, forKey: .topUp)
        calibration = try c.decodeIfPresent(Calibration.self, forKey: .calibration)
        boost = try c.decodeIfPresent(Boost.self, forKey: .boost)
        lowPowerAt = try c.decodeIfPresent(Int.self, forKey: .lowPowerAt)
        nativeHold = try c.decodeIfPresent(Int.self, forKey: .nativeHold)
    }

    /// Clamped to safe values — the helper never trusts the client blindly.
    public var sanitized: ChargeConfig {
        var c = self
        c.limit = min(max(limit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        c.sailRange = min(max(sailRange, Self.sailRangeRange.lowerBound), Self.sailRangeRange.upperBound)
        if let d = dischargeTo { c.dischargeTo = min(max(d, ChargePolicy.safetyFloor + 5), 100) }
        if let h = heatLimit { c.heatLimit = min(max(h, Self.heatLimitRange.lowerBound), Self.heatLimitRange.upperBound) }
        if var t = topUp {
            t.hour = min(max(t.hour, 0), 23); t.minute = min(max(t.minute, 0), 59)
            t.target = min(max(t.target, c.limit), 100)
            t.weekdays = t.weekdays.filter { (1...7).contains($0) }
            c.topUp = t.weekdays.isEmpty ? nil : t
        }
        if var b = boost {
            b.target = min(max(b.target, c.limit), 100)
            b.until = min(b.until, Date().addingTimeInterval(Boost.maxDuration))
            c.boost = b.until > Date() ? b : nil
        }
        if let l = lowPowerAt { c.lowPowerAt = min(max(l, 5), 100) }
        if let h = nativeHold { c.nativeHold = (80...95).contains(h) ? h : nil }
        return c
    }

    /// Whether Low Power Mode should be on right now; nil when the rule is off.
    public func lowPowerWanted(percent: Int, pluggedIn: Bool) -> Bool? {
        guard let at = lowPowerAt else { return nil }
        return !pluggedIn && (at >= 100 || percent <= at)
    }

    /// Charging resumes below this.
    public var resumeAt: Int { max(ChargePolicy.safetyFloor + 5, limit - sailRange) }
}

/// What the helper is doing right now. Returned by `status`.
public struct HelperStatus: Codable, Sendable, Equatable {
    public var version: String
    public var config: ChargeConfig
    public var adapterCut: Bool
    public var reason: String
    public var percent: Int?
    public var pluggedIn: Bool
    public var lastError: String?

    public init(version: String, config: ChargeConfig, adapterCut: Bool, reason: String,
                percent: Int?, pluggedIn: Bool, lastError: String?) {
        self.version = version; self.config = config; self.adapterCut = adapterCut
        self.reason = reason; self.percent = percent; self.pluggedIn = pluggedIn; self.lastError = lastError
    }
}
