import Foundation
import ChargeControl
import Testing

@Suite("ChargePolicy")
struct ChargePolicyTests {
    func cfg(_ limit: Int, sail: Int = 5, discharge: Int? = nil) -> ChargeConfig {
        ChargeConfig(limit: limit, sailRange: sail, dischargeTo: discharge, led: .system)
    }

    func cut(_ pct: Int, _ c: ChargeConfig, plugged: Bool = true, cutNow: Bool = false, native: Int? = nil) -> Bool {
        ChargePolicy.decide(percent: pct, pluggedIn: plugged, config: c, adapterCut: cutNow, nativeLimit: native).cutAdapter
    }

    @Test func noLimitNeverCuts() {
        #expect(!cut(99, cfg(100)))
    }

    @Test func sailingCycle() {
        let c = cfg(60, sail: 5)
        #expect(!cut(58, c))                 // charging up
        #expect(cut(60, c))                  // limit reached
        #expect(cut(57, c, cutNow: true))    // sailing down
        #expect(!cut(55, c, cutNow: true))   // resume point
        #expect(!cut(57, c, cutNow: false))  // charging back up, no flapping
    }

    @Test func unpluggedAlwaysRestores() {
        #expect(!cut(90, cfg(60), plugged: false, cutNow: true))
    }

    @Test func safetyFloorWins() {
        #expect(!cut(10, cfg(60, discharge: 5)))
        #expect(!cut(8, cfg(20), cutNow: true))
    }

    @Test func dischargeThenClear() {
        let c = cfg(100, discharge: 50)
        #expect(cut(70, c))
        let d = ChargePolicy.decide(percent: 50, pluggedIn: true, config: c, adapterCut: true, nativeLimit: nil)
        #expect(!d.cutAdapter && d.dischargeDone)
    }

    @Test func defersToNativeLimit() {
        #expect(!cut(85, cfg(90), native: 80))   // macOS holds at 80 ≤ 90
        #expect(cut(80, cfg(70), native: 80))    // ours is lower: we act
    }

    @Test func sanitizesHostileConfig() {
        let c = ChargeConfig(limit: 1, sailRange: 500, dischargeTo: 0, led: .off).sanitized
        #expect(c.limit == 20 && c.sailRange == 20 && c.dischargeTo == 15)
        #expect(c.resumeAt >= ChargePolicy.safetyFloor + 5)
    }
}

@Suite("ChargePolicy M6")
struct ChargePolicyM6Tests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func run(_ c: ChargeConfig, pct: Int, cut: Bool = false, temp: Double? = nil, heatPaused: Bool = false,
             native: Int? = nil, now: Date = Date()) -> ChargePolicy.Decision {
        ChargePolicy.decide(config: c, .init(percent: pct, pluggedIn: true, adapterCut: cut, nativeLimit: native,
                                             temperature: temp, heatPaused: heatPaused, now: now, calendar: utc))
    }

    @Test func heatPausesChargingWithHysteresis() {
        let c = ChargeConfig(limit: 80, sailRange: 5, dischargeTo: nil, led: .system, heatLimit: 40)
        #expect(run(c, pct: 50, temp: 41).cutAdapter)
        #expect(run(c, pct: 50, temp: 38.5, heatPaused: true).cutAdapter)     // still cooling
        #expect(!run(c, pct: 50, temp: 36.5, heatPaused: true).cutAdapter)    // cooled
        #expect(!run(c, pct: 50, temp: 39).cutAdapter)                        // never got hot
        #expect(!run(c, pct: 85, temp: 45, native: 80).cutAdapter)            // not charging anyway
    }

    @Test func topUpRaisesLimitBeforeDeadline() {
        // Wednesday 2026-11-18; weekdays Mon–Fri at 09:00 → 100%.
        let c = ChargeConfig(limit: 60, sailRange: 5, dischargeTo: nil, led: .system,
                             topUp: .init(weekdays: [2, 3, 4, 5, 6], hour: 9, minute: 0))
        let at = { (h: Int) in self.utc.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: h))! }
        #expect(run(c, pct: 70, now: at(3)).cutAdapter)                // 03:00 — normal 60% limit
        #expect(!run(c, pct: 70, now: at(7)).cutAdapter)               // 07:00 — topping up
        #expect(run(c, pct: 70, now: at(7)).reason.contains("for your schedule"))
        #expect(run(c, pct: 70, now: at(11)).cutAdapter)               // 11:00 — window over
        let sat = utc.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 7))!
        #expect(run(c, pct: 70, now: sat).cutAdapter)                  // weekend: no top-up
    }

    @Test func boostRaisesLimitUntilItExpires() {
        let now = Date()
        var c = ChargeConfig(limit: 70, sailRange: 5, dischargeTo: nil, led: .system,
                             boost: .init(target: 95, until: now.addingTimeInterval(3600)))
        #expect(!run(c, pct: 80, now: now).cutAdapter)
        #expect(run(c, pct: 80, now: now).reason.contains("one-time boost"))
        #expect(run(c, pct: 95, now: now).cutAdapter)                           // reached boost target
        #expect(run(c, pct: 80, now: now.addingTimeInterval(7200)).cutAdapter)  // expired → 70% again
        c.boost = .init(target: 40, until: now.addingTimeInterval(3600))
        #expect(c.sanitized.boost?.target == 70)                                // never lowers the limit
        c.boost = .init(target: 100, until: now.addingTimeInterval(-10))
        #expect(c.sanitized.boost == nil)                                       // expired boosts are dropped
    }

    @Test func calibrationRunsThroughPhases() {
        var c = ChargeConfig(limit: 80, sailRange: 5, dischargeTo: nil, led: .system, calibration: .init())
        #expect(run(c, pct: 60).cutAdapter)
        let toCharge = run(c, pct: 15)
        #expect(!toCharge.cutAdapter && toCharge.calibrationChange == .some(.init(phase: .charging)))

        c.calibration = .init(phase: .charging)
        #expect(run(c, pct: 60, native: 80).reason.contains("Turn off macOS Charge Limit"))
        let now = Date()
        let toRest = run(c, pct: 100, now: now)
        #expect(toRest.calibrationChange == .some(.init(phase: .resting, restUntil: now.addingTimeInterval(3600))))

        c.calibration = .init(phase: .resting, restUntil: now)
        #expect(run(c, pct: 100, now: now.addingTimeInterval(1)).calibrationChange == .some(nil))
    }

    @Test func oldConfigFileStillDecodes() throws {
        let json = #"{"limit":75,"sailRange":5,"led":"off"}"#
        let c = try JSONDecoder().decode(ChargeConfig.self, from: Data(json.utf8))
        #expect(c.limit == 75 && c.led == .off && c.heatLimit == nil && c.topUp == nil)
    }
}
