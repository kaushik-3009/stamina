import BatteryCore
import Foundation
import Testing

@Suite("Insights")
struct InsightTests {
    func battery(_ pct: Int, plugged: Bool, amps: Int = -800, temp: Double = 30, charging: Bool = false,
                 adapterW: Int? = 70) -> BatterySnapshot {
        BatterySnapshot(timestamp: Date(), percent: pct, isCharging: charging, isFullyCharged: false,
                        externalConnected: plugged, remainingCapacity: 4000 * pct / 100, cycleCount: 100,
                        voltage: 12_000, amperage: amps, temperature: temp,
                        adapter: plugged ? AdapterInfo(watts: adapterW, voltage: 20_000, current: 3_000,
                                                       description: nil, isWireless: false, profiles: []) : nil)
    }

    func ids(_ i: InsightInput) -> [String] { InsightEngine.insights(i).map(\.id) }

    @Test func quietWhenNothingToSay() {
        var i = InsightInput()
        i.battery = battery(70, plugged: false)
        i.systemWatts = 5
        i.brightness = 0.4
        #expect(ids(i).isEmpty)
    }

    @Test func runawayAppWithTimeGain() {
        var i = InsightInput()
        i.battery = battery(60, plugged: false)
        i.systemWatts = 10
        i.recentApps = [.init(name: "Chrome", watts: 4), .init(name: "Zed", watts: 0.3)]
        let ins = InsightEngine.insights(i)
        #expect(ins.first?.id == "runaway-Chrome")
        #expect(ins.first?.detail.contains("Quitting it would add") == true)
    }

    @Test func drainVsUsualNamesCulprit() {
        var i = InsightInput()
        i.todayDrain = DischargeStats(watts: 9, minutes: 120)
        i.baselineDrain = DischargeStats(watts: 6, minutes: 900)
        i.todayApps = [AppTotal(app: "Zoom", joules: 9000, cpuSeconds: 0, wakeups: 0)]
        i.baselineAppsPerDay = [AppTotal(app: "Zoom", joules: 1000, cpuSeconds: 0, wakeups: 0)]
        let d = InsightEngine.insights(i).first { $0.id == "drain-high" }
        #expect(d?.title == "Draining 50% faster than usual")
        #expect(d?.detail.contains("Zoom") == true)
        #expect(!ids(i).contains { $0.hasPrefix("spike-") })   // not repeated
    }

    @Test func weakChargerButNotWhileSailing() {
        var i = InsightInput()
        i.battery = battery(50, plugged: true, amps: -500, adapterW: 20)
        i.systemWatts = 30
        #expect(ids(i).contains("charger-weak"))
        i.adapterCutByHelper = true
        #expect(!ids(i).contains("charger-weak"))
    }

    @Test func hotBattery() {
        var i = InsightInput()
        i.battery = battery(50, plugged: false, temp: 46)
        #expect(ids(i).contains("hot"))
    }

    @Test func overnightDrain() {
        var i = InsightInput()
        let wake = Date()
        i.now = wake.addingTimeInterval(600)
        i.lastSleep = SleepSession(start: wake.addingTimeInterval(-8 * 3600), end: wake,
                                   percentStart: 80, percentEnd: 68, pluggedIn: false, wakeReason: "EC.LidOpen")
        #expect(InsightEngine.insights(i).first?.title == "Lost 12% while asleep")
        i.lastSleep?.percentEnd = 77
        #expect(ids(i) == ["sleep-ok"])
    }

    @Test func brightnessTipOnlyOnBattery() {
        var i = InsightInput()
        i.battery = battery(60, plugged: false)
        i.systemWatts = 8
        i.brightness = 1
        #expect(ids(i).contains("brightness"))
        i.battery = battery(60, plugged: true, amps: 0)
        #expect(!ids(i).contains("brightness"))
    }

    @Test func breakdownAddsUp() {
        var i = InsightInput()
        i.systemWatts = 10
        i.brightness = 0.5
        let b = InsightEngine.breakdown(i, liveAppWatts: 3)!
        #expect(abs(b.display + b.apps + b.system - 10) < 0.001)
        #expect(b.display > 1.5 && b.display < 2)
    }
}

@Suite("HistoryStore v2")
struct HistoryStoreV2Tests {
    @Test func dischargeAndSleep() throws {
        let store = try HistoryStore(url: nil)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for m in 0..<40 {
            try store.insert(PowerSample(time: t0.addingTimeInterval(Double(m) * 60), percent: 80 - m / 10,
                                         isCharging: false, externalConnected: false, systemWatts: 6,
                                         batteryWatts: -6, adapterWatts: nil, temperature: 30, brightness: 0.5,
                                         gpuWatts: nil, externalDisplays: 0, lidClosed: false, lowPowerMode: false))
        }
        let d = try store.dischargeWatts(from: t0, to: t0.addingTimeInterval(3600))
        #expect(d?.minutes == 40)
        #expect(abs((d?.watts ?? 0) - 6) < 0.01)

        // Survives rollup into hourly rows.
        try store.rollUp(before: t0.addingTimeInterval(7200))
        let after = try store.dischargeWatts(from: t0.addingTimeInterval(-3600), to: t0.addingTimeInterval(7200))
        #expect(after?.minutes == 40)

        let s = SleepSession(start: t0, end: t0.addingTimeInterval(8 * 3600), percentStart: 80, percentEnd: 76,
                             pluggedIn: false, wakeReason: nil)
        try store.insert(s)
        #expect(try store.sleepSessions(since: t0) == [s])
    }
}
