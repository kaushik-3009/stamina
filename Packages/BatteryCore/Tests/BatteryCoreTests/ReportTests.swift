import BatteryCore
import Foundation
import Testing

@Suite("Battery report")
struct ReportTests {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    // Monday 2026-11-02 00:00 UTC
    var monday: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 2))! }

    /// Two weeks: weekdays 9–17 on battery (heavier 14–16), plugged in at 100% evenings/nights.
    func hours() -> [HourDetail] {
        (0..<(14 * 24)).map { i in
            let start = monday.addingTimeInterval(Double(i) * 3600)
            let hod = i % 24, weekday = (i / 24) % 7 < 5
            let onBattery = weekday && (9..<17).contains(hod)
            let watts = (14..<16).contains(hod) ? 15.0 : 6.0
            return HourDetail(start: start, minutes: 60, batteryMinutes: onBattery ? 60 : 0,
                              chargingMinutes: !onBattery && hod == 17 ? 60 : 0,
                              avgPercent: onBattery ? 60 : 100, minPercent: onBattery && hod == 16 ? 15 : 50,
                              maxPercent: 100, dischargeWh: onBattery ? watts : 0, brightness: onBattery ? 0.9 : nil)
        }
    }

    @Test func buildsHabitsAndHeatmap() throws {
        let r = try #require(ReportBuilder.build(hours: hours(), apps: [AppTotal(app: "Xcode", joules: 5000, cpuSeconds: 0, wakeups: 0)],
                                                 health: [], fullWh: 52, now: monday.addingTimeInterval(14 * 86_400), calendar: cal))
        #expect(abs(r.batteryHoursPerDay - 80.0 / 14) < 0.01)              // 10 weekdays × 8 h
        #expect(r.highChargeHoursPerWeek > 100)                             // nights at 100 %
        #expect(r.deepDischargeDays == 10)
        #expect(r.heatmap[14]! == 15 && r.heatmap[10]! == 6)                // Monday 2 PM vs 10 AM
        #expect(r.heatmap[5 * 24 + 14] == nil)                              // Saturday: no battery use
        #expect(r.heaviestSlot?.label == "Weekdays around 2 PM")
        #expect(r.chargingByHour[17] > 0.9)
        #expect((r.displayShare ?? 0) > 0.3)
        #expect(r.topApps.first?.name == "Xcode")
    }

    @Test func habitInsightsFire() throws {
        var i = InsightInput()
        i.report = ReportBuilder.build(hours: hours(), apps: [], health: [], fullWh: 52,
                                       now: monday.addingTimeInterval(14 * 86_400), calendar: cal)
        i.limit = 100
        let ids = Set(InsightEngine.insights(i).map(\.id))
        #expect(ids.isSuperset(of: ["habit-full", "habit-deep", "habit-screen", "habit-heavy"]))
        i.limit = 80
        #expect(!InsightEngine.insights(i).map(\.id).contains("habit-full"))   // already limited
    }

    @Test func backgroundAppsOnlyOnBattery() {
        var i = InsightInput()
        i.backgroundApps = [.init(name: "Slack", watts: 0.9)]
        #expect(!InsightEngine.insights(i).map(\.id).contains("background"))    // no battery info → not on battery
        i.adapterCutByHelper = true
        let bg = InsightEngine.insights(i).first { $0.id == "background" }
        #expect(bg?.action == .quitApp("Slack"))
    }
}

import ChargeControl

@Test func lowPowerRule() {
    var c = ChargeConfig.default
    #expect(c.lowPowerWanted(percent: 10, pluggedIn: false) == nil)
    c.lowPowerAt = 30
    #expect(c.lowPowerWanted(percent: 31, pluggedIn: false) == false)
    #expect(c.lowPowerWanted(percent: 30, pluggedIn: false) == true)
    #expect(c.lowPowerWanted(percent: 10, pluggedIn: true) == false)
    c.lowPowerAt = 100
    #expect(c.lowPowerWanted(percent: 99, pluggedIn: false) == true)
    c.lowPowerAt = 1
    #expect(c.sanitized.lowPowerAt == 5)
}

@Test func chargeSessionsGroupHours() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func h(_ i: Int, _ ch: Int, _ mn: Int, _ mx: Int) -> HourDetail {
        HourDetail(start: t0.addingTimeInterval(Double(i) * 3600), minutes: 60, batteryMinutes: 0, chargingMinutes: ch,
                   avgPercent: 50, minPercent: mn, maxPercent: mx, dischargeWh: 0, brightness: nil)
    }
    let s = ReportBuilder.sessions([h(0, 60, 30, 60), h(1, 60, 60, 85), h(2, 0, 85, 85), h(3, 30, 85, 90), h(8, 40, 40, 70)])
    #expect(s.count == 2)
    #expect(s[0].from == 40 && s[0].to == 70)
    #expect(s[1].from == 30 && s[1].to == 90 && s[1].minutes == 150)
}
