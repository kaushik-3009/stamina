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
