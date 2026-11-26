import Foundation
import Testing
@testable import BatteryCore

struct SleepLogTests {
    @Test func countsDarkWakesAndNamesTheCause() {
        let log = """
        2026-11-25 10:08:26 -0500 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/Maintenance Using BATT (Charge:59%) 13 secs
        2026-11-25 10:09:03 -0500 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty bluetooth-pcie/ Using BATT (Charge:59%) 8 secs
        2026-11-25 10:19:07 -0500 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty bluetooth-pcie/ Using BATT (Charge:58%) 6 secs
        2026-11-25 10:24:44 -0500 Wake Requests       \t[*process=dasd request=SleepService deltaSecs=976]
        2026-11-25 11:24:26 -0500 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to wifibt Using BATT (Charge:58%) 16 secs
        """
        let f = ISO8601DateFormatter()
        let s = SleepLog.summarize(log, from: f.date(from: "2026-11-25T15:00:00Z")!, to: f.date(from: "2026-11-25T15:30:00Z")!)
        #expect(s.darkWakes == 3)
        #expect(s.seconds == 27)
        #expect(s.mainCause == "Bluetooth or Wi-Fi")
        #expect(s.causes["scheduled system tasks"] == 1)
    }
}

struct StoreV4Tests {
    @Test func storesWakesFocusUnplugsAndChargers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v4-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try HistoryStore(url: url)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        try store.insert(SleepSession(start: t, end: t.addingTimeInterval(8 * 3600), percentStart: 80, percentEnd: 70,
                                      pluggedIn: false, wakeReason: nil, darkWakes: 12, darkSeconds: 90, wakeCause: "network activity"))
        let s = try store.sleepSessions(since: t.addingTimeInterval(-1)).first
        #expect(s?.darkWakes == 12 && s?.wakeCause == "network activity")

        try store.addFocus(app: "Safari", seconds: 600, at: t)
        try store.addFocus(app: "Safari", seconds: 300, at: t.addingTimeInterval(60))
        #expect(try store.focusSeconds(from: t.addingTimeInterval(-3600), to: t.addingTimeInterval(3600))["Safari"] == 900)

        try store.recordUnplug(at: t, percent: 80)
        #expect(try store.unplugs(since: t.addingTimeInterval(-1)).count == 1)

        let c = ChargerRecord(name: "96W USB-C Power Adapter", watts: 96, peakWatts: 40)
        try store.recordCharger(c, newSession: true, at: t)
        var c2 = c; c2.peakWatts = 61
        try store.recordCharger(c2, newSession: false, at: t.addingTimeInterval(600))
        try store.recordCharger(c, newSession: true, at: t.addingTimeInterval(86_400))
        let saved = try store.chargers()
        #expect(saved.count == 1)
        #expect(saved[0].sessions == 2 && saved[0].peakWatts == 61)
    }
}

struct ScreenCalibrationTests {
    @Test func fitsSlopeOfBrightnessSquared() {
        let pts = ScreenCalibration.levels.map { b in (b, 5 + 6 * b * b + (b == 0.4 ? 0.1 : -0.05)) }
        let f = ScreenCalibration.fit(pts)
        #expect(f != nil && abs(f!.slope - 6) < 0.3 && f!.r2 > 0.95)
    }
}

struct WakeSchedulerTests {
    @Test func namesWhatScheduledTheWakes() {
        let log = """
        2026-11-25 10:08:41 -0500 Wake Requests       \t[*process=dasd request=SleepService deltaSecs=946 wakeAt=2026-11-25 10:24:26 info="com.apple.dasd:501:com.apple.intelligenceflow.toolbox.update.fastpass"] [process=mDNSResponder request=Maintenance deltaSecs=7199 wakeAt=2026-11-25 12:08:39 info="upkeep wake"]
        2026-11-25 10:09:12 -0500 Wake Requests       \t[*process=dasd request=SleepService deltaSecs=1016 wakeAt=2026-11-25 10:26:08 info="com.apple.dasd:501:com.apple.intelligenceflow.toolbox.update.fastpass"]
        2026-11-25 10:19:14 -0500 Wake Requests       \t[*process=powerd request=UserWake deltaSecs=939 wakeAt=2026-11-25 10:34:54 info="com.apple.alarm.user-invisible-com.apple.acmd.alarm,368"]
        """
        let f = ISO8601DateFormatter()
        let s = SleepLog.summarize(log, from: f.date(from: "2026-11-25T15:00:00Z")!, to: f.date(from: "2026-11-25T15:30:00Z")!)
        #expect(s.scheduler == "Apple Intelligence updates")
        #expect(s.schedulerCount == 2)
        #expect(SleepLog.friendlyScheduler(process: "powerd", info: "com.apple.alarm.user-invisible-com.apple.acmd.alarm,368") == "a system alarm (acmd)")
        #expect(SleepLog.friendlyScheduler(process: "mDNSResponder", info: "upkeep wake") == "network upkeep (mDNSResponder)")
    }
}
