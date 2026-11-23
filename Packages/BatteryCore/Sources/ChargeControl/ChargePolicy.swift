import Foundation

/// The charge-limit state machine as a pure function, so every edge case is
/// unit-testable without hardware.
///
/// The only lever on macOS 27 is `CHIE` (adapter cutoff): when "cut", the Mac
/// runs from its battery while plugged in. A limit therefore works as sailing:
/// charge to `limit`, cut the adapter, drift down to `resumeAt`, charge again.
/// When macOS's own Charge Limit is active and at or below our limit, macOS
/// holds the battery itself (better: no cycling), so we stay out of the way.
///
/// Priority: unplugged → safety floor → calibration → heat → discharge →
/// top-up schedule → limit/sailing.
public enum ChargePolicy {
    /// Never run from the battery below this, whatever the config says.
    public static let safetyFloor = 10
    /// Heat pause releases this many °C below the limit (hysteresis).
    public static let heatHysteresis = 3.0

    public struct Inputs: Sendable {
        public var percent: Int
        public var pluggedIn: Bool
        public var adapterCut: Bool
        public var nativeLimit: Int?
        public var temperature: Double?
        public var heatPaused: Bool
        public var now: Date
        public var calendar: Calendar

        public init(percent: Int, pluggedIn: Bool, adapterCut: Bool, nativeLimit: Int? = nil,
                    temperature: Double? = nil, heatPaused: Bool = false, now: Date = Date(),
                    calendar: Calendar = .current) {
            self.percent = percent; self.pluggedIn = pluggedIn; self.adapterCut = adapterCut
            self.nativeLimit = nativeLimit; self.temperature = temperature; self.heatPaused = heatPaused
            self.now = now; self.calendar = calendar
        }
    }

    public struct Decision: Equatable, Sendable {
        public var cutAdapter: Bool
        public var reason: String
        /// The one-shot discharge target was reached; clear it from the config.
        public var dischargeDone: Bool = false
        /// Heat pause state to remember for the next evaluation.
        public var heatPaused: Bool = false
        /// New calibration state (nil inside = finished) when it changed.
        public var calibrationChange: ChargeConfig.Calibration?? = nil
    }

    /// Back-compat entry point used by the original tests and callers.
    public static func decide(percent: Int, pluggedIn: Bool, config: ChargeConfig,
                              adapterCut: Bool, nativeLimit: Int?) -> Decision {
        decide(config: config, Inputs(percent: percent, pluggedIn: pluggedIn, adapterCut: adapterCut,
                                      nativeLimit: nativeLimit))
    }

    public static func decide(config raw: ChargeConfig, _ i: Inputs) -> Decision {
        let c = raw.sanitized
        guard i.pluggedIn else {
            return Decision(cutAdapter: false, reason: "On battery")
        }
        if i.percent <= safetyFloor {
            return Decision(cutAdapter: false, reason: "Charging, battery below \(safetyFloor)%",
                            dischargeDone: c.dischargeTo != nil)
        }

        // Calibration overrides everything else (except safety).
        if let cal = c.calibration {
            return calibrate(cal, i)
        }

        // Heat protection: pause charging while hot (only matters if we'd charge).
        var heatPaused = false
        if let h = c.heatLimit, let t = i.temperature {
            let hot = t >= Double(h) || (i.heatPaused && t > Double(h) - heatHysteresis)
            if hot && i.percent < effectiveLimit(c, i) {
                return Decision(cutAdapter: true,
                                reason: "Battery \(Int(t.rounded())) °C. Charging paused until it cools to \(h - Int(heatHysteresis)) °C",
                                heatPaused: true)
            }
            heatPaused = false
        }

        var dischargeDone = false
        if let target = c.dischargeTo {
            if i.percent > target {
                return Decision(cutAdapter: true, reason: "Discharging to \(target)%", heatPaused: heatPaused)
            }
            dischargeDone = true
        }

        let limit = effectiveLimit(c, i)
        let topUpActive = limit > c.limit
        let why = boostActive(c, i) ? "one-time boost" : "your schedule"
        if limit >= 100 {
            return Decision(cutAdapter: false, reason: topUpActive ? "Charging to 100% for \(why)" : "Charging normally",
                            dischargeDone: dischargeDone)
        }
        // macOS's own limit holds the battery on the charger. While we cut the
        // charger macOS sees "on battery" and its policy disappears, so trust the
        // limit Stamina turned on (nativeHold) then.
        let native = i.nativeLimit ?? (i.adapterCut ? c.nativeHold : nil)
        if let native, native <= limit {
            // A point or two over is normal at a hold; only drain when clearly above.
            if i.percent > limit + 2 || (i.adapterCut && i.percent > limit) {
                return Decision(cutAdapter: true, reason: "Running on battery down to \(limit)%, then holding there",
                                dischargeDone: dischargeDone)
            }
            return Decision(cutAdapter: false, reason: "Held at \(native)% on the charger. The battery is resting",
                            dischargeDone: dischargeDone)
        }
        let resume = topUpActive ? limit - 1 : c.resumeAt
        if i.percent >= limit {
            return Decision(cutAdapter: true, reason: "Limit \(limit)% reached. Running on battery to \(resume)%",
                            dischargeDone: dischargeDone)
        }
        if i.adapterCut && i.percent > resume {
            return Decision(cutAdapter: true, reason: "Resting on the charger. Charging resumes at \(resume)%",
                            dischargeDone: dischargeDone)
        }
        return Decision(cutAdapter: false,
                        reason: topUpActive ? "Charging to \(limit)% for \(why)" : "Charging to \(limit)%",
                        dischargeDone: dischargeDone)
    }

    /// The limit right now, raised during a top-up window or a one-time boost.
    public static func effectiveLimit(_ c: ChargeConfig, _ i: Inputs) -> Int {
        var limit = c.limit
        if boostActive(c, i), let b = c.boost { limit = max(limit, b.target) }
        guard let t = c.topUp, let deadline = nextDeadline(t, after: i.now.addingTimeInterval(-ChargeConfig.TopUp.grace), calendar: i.calendar)
        else { return limit }
        let start = deadline.addingTimeInterval(-ChargeConfig.TopUp.lead)
        let end = deadline.addingTimeInterval(ChargeConfig.TopUp.grace)
        return (start...end).contains(i.now) ? max(limit, t.target) : limit
    }

    static func boostActive(_ c: ChargeConfig, _ i: Inputs) -> Bool {
        guard let b = c.boost else { return false }
        return i.now < b.until
    }

    /// The first scheduled time at or after `date`.
    public static func nextDeadline(_ t: ChargeConfig.TopUp, after date: Date, calendar: Calendar) -> Date? {
        (0..<8).compactMap { d -> Date? in
            guard let day = calendar.date(byAdding: .day, value: d, to: calendar.startOfDay(for: date)),
                  t.weekdays.contains(calendar.component(.weekday, from: day)),
                  let at = calendar.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: day),
                  at >= date else { return nil }
            return at
        }.first
    }

    static func calibrate(_ cal: ChargeConfig.Calibration, _ i: Inputs) -> Decision {
        switch cal.phase {
        case .discharging:
            if i.percent > ChargeConfig.Calibration.dischargeTarget {
                return Decision(cutAdapter: true, reason: "Calibrating 1/3: discharging to \(ChargeConfig.Calibration.dischargeTarget)%")
            }
            return Decision(cutAdapter: false, reason: "Calibrating 2/3: charging to 100%",
                            calibrationChange: .some(.init(phase: .charging)))
        case .charging:
            if let n = i.nativeLimit, n < 100 {
                return Decision(cutAdapter: false,
                                reason: "Calibration waiting. Turn off macOS Charge Limit (\(n)%) in System Settings → Battery")
            }
            if i.percent >= 100 {
                return Decision(cutAdapter: false, reason: "Calibrating 3/3: resting at 100% for an hour",
                                calibrationChange: .some(.init(phase: .resting,
                                                               restUntil: i.now.addingTimeInterval(ChargeConfig.Calibration.rest))))
            }
            return Decision(cutAdapter: false, reason: "Calibrating 2/3: charging to 100%")
        case .resting:
            if let until = cal.restUntil, i.now >= until {
                return Decision(cutAdapter: false, reason: "Calibration complete", calibrationChange: .some(nil))
            }
            return Decision(cutAdapter: false, reason: "Calibrating 3/3: resting at 100%")
        }
    }

    /// How soon to check again: faster near a threshold, slow otherwise.
    public static func nextCheck(percent: Int, config: ChargeConfig) -> TimeInterval {
        let c = config.sanitized
        if c.calibration != nil || c.heatLimit != nil { return 30 }
        let targets = [c.limit, c.resumeAt, c.dischargeTo ?? -100, safetyFloor]
        let distance = targets.map { abs($0 - percent) }.min() ?? 100
        return distance <= 2 ? 10 : 60
    }
}
