import Foundation

/// What the user asked for. Persisted by the helper; sent by the app over XPC.
public struct ChargeConfig: Codable, Sendable, Equatable {
    /// Stop charging at this percent. 100 = no limit.
    public var limit: Int
    /// Sailing range: once at the limit, run from the battery until it drops
    /// this many percent, then charge again. Avoids constant micro-charging.
    public var sailRange: Int
    /// One-shot: run from the battery (while plugged in) down to this percent.
    public var dischargeTo: Int?
    public var led: LEDMode

    public enum LEDMode: String, Codable, Sendable, CaseIterable {
        case system      // macOS controls the MagSafe LED
        case off         // LED off
    }

    public static let `default` = ChargeConfig(limit: 100, sailRange: 5, dischargeTo: nil, led: .system)
    public static let limitRange = 20...100
    public static let sailRangeRange = 1...20

    public init(limit: Int, sailRange: Int, dischargeTo: Int?, led: LEDMode) {
        self.limit = limit; self.sailRange = sailRange; self.dischargeTo = dischargeTo; self.led = led
    }

    /// Clamped to safe values — the helper never trusts the client blindly.
    public var sanitized: ChargeConfig {
        var c = self
        c.limit = min(max(limit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        c.sailRange = min(max(sailRange, Self.sailRangeRange.lowerBound), Self.sailRangeRange.upperBound)
        if let d = dischargeTo { c.dischargeTo = min(max(d, ChargePolicy.safetyFloor + 5), 100) }
        return c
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
