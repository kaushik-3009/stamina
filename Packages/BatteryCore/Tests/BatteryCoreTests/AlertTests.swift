import BatteryCore
import Foundation
import Testing

@Suite("Alerts")
struct AlertTests {
    let all = Set(AlertKind.allCases)

    func eval(_ i: AlertInput, _ s: inout AlertState, enabled: Set<AlertKind>? = nil) -> [String] {
        AlertEngine.evaluate(i, enabled: enabled ?? all, lowThreshold: 20, state: &s).map(\.id)
    }

    @Test func lowBatteryFiresOnceThenCritical() {
        var s = AlertState()
        #expect(eval(.init(percent: 25, pluggedIn: false, limit: 100), &s).isEmpty)
        #expect(eval(.init(percent: 20, pluggedIn: false, limit: 100), &s) == ["low"])
        #expect(eval(.init(percent: 19, pluggedIn: false, limit: 100), &s).isEmpty)
        #expect(eval(.init(percent: 10, pluggedIn: false, limit: 100), &s) == ["low-critical"])
        #expect(eval(.init(percent: 9, pluggedIn: false, limit: 100), &s).isEmpty)
        _ = eval(.init(percent: 9, pluggedIn: true, limit: 100), &s)          // plugging in re-arms
        #expect(eval(.init(percent: 18, pluggedIn: false, limit: 100), &s) == ["low"])
    }

    @Test func limitFiresOncePerPlugIn() {
        var s = AlertState()
        #expect(eval(.init(percent: 79, pluggedIn: true, limit: 80), &s).isEmpty)
        #expect(eval(.init(percent: 80, pluggedIn: true, limit: 80), &s) == ["limit"])
        #expect(eval(.init(percent: 80, pluggedIn: true, limit: 80), &s).isEmpty)
        _ = eval(.init(percent: 78, pluggedIn: false, limit: 80), &s)
        #expect(eval(.init(percent: 80, pluggedIn: true, limit: 80), &s) == ["limit"])
        var fresh = AlertState()
        #expect(eval(.init(percent: 100, pluggedIn: true, limit: 100), &fresh).isEmpty)          // no limit set
    }

    @Test func runawayAndHotHaveCooldowns() {
        var s = AlertState()
        let t0 = Date()
        let i = AlertInput(percent: 60, pluggedIn: false, limit: 100, temperature: 41, runaway: ("Chrome", "Averaging 4 W"), now: t0)
        #expect(eval(i, &s) == ["runaway-Chrome", "hot"])
        var later = i; later.now = t0.addingTimeInterval(3600)
        #expect(eval(later, &s).isEmpty)
        later.now = t0.addingTimeInterval(7 * 3600)
        #expect(eval(later, &s) == ["runaway-Chrome", "hot"])
    }

    @Test func disabledKindsStayQuiet() {
        var s = AlertState()
        #expect(eval(.init(percent: 5, pluggedIn: false, limit: 100, temperature: 45), &s, enabled: [.limitReached]).isEmpty)
    }
}
