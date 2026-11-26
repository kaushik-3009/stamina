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
        i.historyDays = 10
        i.todayDrain = DischargeStats(watts: 9, minutes: 120)
        i.baselineDrain = DischargeStats(watts: 6, minutes: 900)
        i.todayApps = [AppTotal(app: "Zoom", joules: 9000, cpuSeconds: 0, wakeups: 0)]
        i.baselineAppsPerDay = [AppTotal(app: "Zoom", joules: 1000, cpuSeconds: 0, wakeups: 0)]
        let d = InsightEngine.insights(i).first { $0.id == "drain-high" }
        #expect(d?.title == "Draining 50% faster than usual")
        #expect(d?.detail.contains("Zoom") == true)
        #expect(!ids(i).contains { $0.hasPrefix("spike-") })   // not repeated
    }

    @Test func comparisonsWaitForAWeek() {
        var i = InsightInput()
        i.todayDrain = DischargeStats(watts: 3, minutes: 120)
        i.baselineDrain = DischargeStats(watts: 6, minutes: 900)
        i.historyDays = 3
        #expect(!ids(i).contains("drain-low"))
        i.historyDays = 8
        #expect(ids(i).contains("drain-low"))
    }

    @Test func spikeIsInShareOfBatteryWithPlainNames() {
        var i = InsightInput()
        i.historyDays = 9
        i.fullWh = 50                                   // 180 kJ per charge
        i.todayApps = [AppTotal(app: "mediaanalysisd", joules: 18_000, cpuSeconds: 0, wakeups: 0),   // 10%
                       AppTotal(app: "tiny", joules: 600, cpuSeconds: 0, wakeups: 0)]
        i.baselineAppsPerDay = [AppTotal(app: "mediaanalysisd", joules: 1_800, cpuSeconds: 0, wakeups: 0),
                                AppTotal(app: "tiny", joules: 50, cpuSeconds: 0, wakeups: 0)]
        let s = InsightEngine.insights(i).first { $0.id.hasPrefix("spike-") }
        #expect(s?.title == "Photos analysis used 10% of a full charge today")
        #expect(s?.detail.contains("Usually about 1%") == true)
        #expect(!ids(i).contains("spike-tiny"))          // 12× of nothing is not news
    }

    @Test func busySystemTaskAndLowAccessory() {
        var i = InsightInput()
        i.battery = battery(60, plugged: false)
        i.systemWatts = 9
        i.recentApps = [.init(name: "mds_stores", watts: 1.2), .init(name: "mdworker_shared", watts: 0.6)]
        i.devices = [DeviceBattery(name: "Magic Mouse", kind: .mouse, percent: 8)]
        let all = ids(i)
        #expect(all.contains("task-Spotlight indexing"))
        #expect(!all.contains { $0.hasPrefix("runaway-") })
        #expect(all.contains("device-Magic Mouse"))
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

@Suite("Predictions")
struct PredictionTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func snap(_ pct: Int, plugged: Bool = false, charging: Bool = false, amps: Int = -500) -> BatterySnapshot {
        BatterySnapshot(timestamp: Date(), percent: pct, isCharging: charging, isFullyCharged: false,
                        externalConnected: plugged, designCapacity: 5000, fullChargeCapacity: 4400,
                        nominalChargeCapacity: 4350, remainingCapacity: 4400 * pct / 100, cycleCount: 446,
                        voltage: 12_500, amperage: amps)
    }

    /// Weeks of history: unplugged 09:00–13:00 every day at 6 W, plugged otherwise.
    func history(days: Int, end: Date) -> [HourSummary] {
        (0..<(days * 24)).map { h in
            let t = end.addingTimeInterval(-Double(h + 1) * 3600)
            let hour = utc.component(.hour, from: t)
            let out = (9..<13).contains(hour)
            return HourSummary(start: t, minutes: 60, batteryMinutes: out ? 60 : 0, dischargeWh: out ? 6 : 0)
        }
    }

    @Test func slotIndexMondayMidnightIsZero() {
        // 2026-11-16 is a Monday.
        let mon = utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 0))!
        #expect(UsageProfile.slotIndex(mon, calendar: utc) == 0)
        #expect(UsageProfile.slotIndex(mon.addingTimeInterval(6 * 86_400 + 23 * 3600), calendar: utc) == 167)
    }

    @Test func timeToEmptyBlendsAndBrackets() {
        let b = snap(50)   // 2200 mAh × 12.5 V = 27.5 Wh
        let e = Predictor.timeToEmpty(battery: b, instantWatts: 11, recentWatts: 5.5, profile: nil)!
        #expect(e.low < e.minutes && e.minutes < e.high)
        #expect(e.low == 150)          // 27.5 Wh / 11 W
        #expect(e.basis == "now + last 15 min")
    }

    @Test func timeToTargetSlowsAbove80() {
        var b = snap(70, plugged: true, charging: true, amps: 2000)
        let to80 = Predictor.timeToTarget(battery: b, target: 80)!
        b.percent = 70
        let to90 = Predictor.timeToTarget(battery: b, target: 90)!
        #expect(to90 > to80 * 2)       // the last 10% costs more than the first
    }

    @Test func adviceLearnsThenAdvises() {
        let now = utc.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 7))!
        let young = UsageProfile.build(history(days: 1, end: now), calendar: utc)
        #expect(ChargingAdvisor.advise(profile: young, battery: snap(80), limit: 80, now: now, calendar: utc).title
                == "Learning your routine")

        let p = UsageProfile.build(history(days: 14, end: now), calendar: utc)
        let a = ChargingAdvisor.advise(profile: p, battery: snap(80, plugged: true), limit: 80, now: now, calendar: utc)
        // 4 h × 6 W = 24 Wh of 55 Wh ≈ 44% + 10% spare = 54%.
        #expect(a.neededPercent == 54)
        #expect(a.title == "80% is plenty")
        let tight = ChargingAdvisor.advise(profile: p, battery: snap(80, plugged: true), limit: 50, now: now, calendar: utc)
        #expect(tight.suggestedLimit == 55)
    }

    @Test func healthForecast() {
        let b = snap(80)   // health 4350/5000 = 87%, 446 cycles
        let f = HealthForecaster.forecast(history: [], current: b)!
        #expect(abs(f.health - 0.87) < 0.001)
        #expect(f.cyclesTo80 == 240)
        #expect(f.date80 == nil)

        let now = Date()
        let hist = (0..<30).map { d in
            HealthPoint(day: now.addingTimeInterval(-Double(29 - d) * 86_400), health: 0.88 - Double(d) * 0.0003, cycles: 416 + d)
        }
        let g = HealthForecaster.forecast(history: hist, current: b, now: now)!
        #expect(g.date80 != nil)
        #expect((g.lossPerMonth ?? 0) > 0.005)
    }

    @Test func storeHourSummariesAndHealth() throws {
        let store = try HistoryStore(url: nil)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000 / 3600 * 3600)
        for m in 0..<90 {
            try store.insert(PowerSample(time: t0.addingTimeInterval(Double(m) * 60), percent: 80,
                                         isCharging: false, externalConnected: m >= 60,
                                         batteryWatts: m >= 60 ? 0 : -6))
        }
        try store.rollUp(before: t0.addingTimeInterval(3600))
        let hrs = try store.hourSummaries(since: t0)
        #expect(hrs.count == 2)
        #expect(hrs[0].batteryMinutes == 60 && abs(hrs[0].dischargeWh - 6) < 0.01)
        #expect(hrs[1].batteryMinutes == 0 && hrs[1].minutes == 30)

        try store.recordHealth(HealthPoint(day: t0, health: 0.87, cycles: 446))
        try store.recordHealth(HealthPoint(day: t0.addingTimeInterval(60), health: 0.86, cycles: 447))
        #expect(try store.healthHistory().count == 1)
    }
}

import CryptoKit
import Licensing

@Suite("Licensing")
struct LicensingTests {
    let key = Curve25519.Signing.PrivateKey()
    var pub: String { key.publicKey.rawRepresentation.base64EncodedString() }

    @Test func issueAndVerify() throws {
        let k = try LicenseCodec.issue(License(email: "a@b.c"), privateKey: key)
        #expect(k.hasPrefix("STM1-"))
        #expect(try LicenseCodec.verify(k, publicKeyBase64: pub).email == "a@b.c")
    }

    @Test func rejectsTamperingAndOtherKeys() throws {
        let k = try LicenseCodec.issue(License(email: "a@b.c"), privateKey: key)
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        #expect(throws: LicenseError.badSignature) { try LicenseCodec.verify(k, publicKeyBase64: other) }
        // Swap the payload for a different email, keep the signature.
        let forged = try LicenseCodec.issue(License(email: "evil@x.y"), privateKey: Curve25519.Signing.PrivateKey())
        let mixed = String(forged.split(separator: ".")[0]) + "." + String(k.split(separator: ".")[1])
        #expect(throws: LicenseError.badSignature) { try LicenseCodec.verify(mixed, publicKeyBase64: pub) }
        #expect(throws: LicenseError.malformed) { try LicenseCodec.verify("hello", publicKeyBase64: pub) }
    }

    @Test func trialThenFreeThenPro() throws {
        let d = UserDefaults(suiteName: "test-\(UUID())")!
        let file = FileManager.default.temporaryDirectory.appending(path: "trial-\(UUID())")
        let store = LicenseStore(defaults: d, trialFile: file, publicKey: pub)
        let t0 = Date()
        #expect(store.plan(now: t0) == .trial(daysLeft: 14))
        #expect(store.plan(now: t0.addingTimeInterval(13.5 * 86_400)) == .trial(daysLeft: 1))
        #expect(store.plan(now: t0.addingTimeInterval(15 * 86_400)) == .free)

        // Clearing preferences doesn't restart the trial (file remembers).
        d.removeObject(forKey: "trialStart")
        #expect(store.plan(now: t0.addingTimeInterval(15 * 86_400)) == .free)

        try store.activate(try LicenseCodec.issue(License(email: "a@b.c"), privateKey: key))
        #expect(store.plan(now: t0.addingTimeInterval(400 * 86_400)).isPro)
    }

    @Test func builtInPublicKeyIsReal() {
        #expect(Data(base64Encoded: LicenseCodec.publicKeyBase64)?.count == 32)
    }
}
