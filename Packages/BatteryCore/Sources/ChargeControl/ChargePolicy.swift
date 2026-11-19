import Foundation

/// The charge-limit state machine as a pure function, so every edge case is
/// unit-testable without hardware.
///
/// The only lever on macOS 27 is `CHIE` (adapter cutoff): when "cut", the Mac
/// runs from its battery while plugged in. A limit therefore works as sailing:
/// charge to `limit`, cut the adapter, drift down to `resumeAt`, charge again.
/// When macOS's own Charge Limit is active and at or below our limit, macOS
/// holds the battery itself (better: no cycling), so we stay out of the way.
public enum ChargePolicy {
    /// Never run from the battery below this, whatever the config says.
    public static let safetyFloor = 10

    public struct Decision: Equatable, Sendable {
        public var cutAdapter: Bool
        public var reason: String
        /// The one-shot discharge target was reached; clear it from the config.
        public var dischargeDone: Bool = false
    }

    public static func decide(percent: Int, pluggedIn: Bool, config: ChargeConfig,
                              adapterCut: Bool, nativeLimit: Int?) -> Decision {
        guard pluggedIn else {
            return Decision(cutAdapter: false, reason: "On battery")
        }
        if percent <= safetyFloor {
            return Decision(cutAdapter: false, reason: "Charging — battery below \(safetyFloor)%",
                            dischargeDone: config.dischargeTo != nil)
        }

        var dischargeDone = false
        if let target = config.dischargeTo {
            if percent > target {
                return Decision(cutAdapter: true, reason: "Discharging to \(target)%")
            }
            dischargeDone = true
        }

        let c = config.sanitized
        if c.limit >= 100 {
            return Decision(cutAdapter: false, reason: "Charging normally", dischargeDone: dischargeDone)
        }
        if let native = nativeLimit, native <= c.limit {
            return Decision(cutAdapter: false, reason: "macOS holds the battery at \(native)%",
                            dischargeDone: dischargeDone)
        }
        if percent >= c.limit {
            return Decision(cutAdapter: true, reason: "Limit \(c.limit)% reached — running on battery to \(c.resumeAt)%",
                            dischargeDone: dischargeDone)
        }
        if adapterCut && percent > c.resumeAt {
            return Decision(cutAdapter: true, reason: "Sailing — charging resumes at \(c.resumeAt)%",
                            dischargeDone: dischargeDone)
        }
        return Decision(cutAdapter: false, reason: "Charging to \(c.limit)%", dischargeDone: dischargeDone)
    }

    /// How soon to check again: faster near a threshold, slow otherwise.
    public static func nextCheck(percent: Int, config: ChargeConfig) -> TimeInterval {
        let c = config.sanitized
        let targets = [c.limit, c.resumeAt, c.dischargeTo ?? -100, safetyFloor]
        let distance = targets.map { abs($0 - percent) }.min() ?? 100
        return distance <= 2 ? 10 : 60
    }
}
