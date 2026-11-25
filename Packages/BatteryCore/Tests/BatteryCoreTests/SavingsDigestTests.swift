import Foundation
import BatteryCore
import Testing

@Suite("Limit savings and weekly digest")
struct SavingsDigestTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func hour(_ hAgo: Int, plugged: Bool, charging: Int = 0, pct: Double, min: Int? = nil, max: Int? = nil, wh: Double = 0) -> HourDetail {
        HourDetail(start: now.addingTimeInterval(Double(-hAgo) * 3600), minutes: 60,
                   batteryMinutes: plugged ? 0 : 60, chargingMinutes: charging, avgPercent: pct,
                   minPercent: min ?? Int(pct), maxPercent: max ?? Int(pct), dischargeWh: wh, brightness: nil)
    }

    @Test func countsHeldAndFullHours() {
        var hours: [HourDetail] = []
        for h in 1...20 { hours.append(hour(h, plugged: true, pct: 80)) }               // held at 80
        for h in 21...25 { hours.append(hour(h, plugged: true, pct: 100)) }             // sat full
        hours.append(hour(26, plugged: true, charging: 60, pct: 60, min: 40, max: 80))  // charging: neither
        hours.append(hour(27, plugged: false, pct: 70, wh: 8))                          // on battery: neither
        let s = LimitSavingsBuilder.build(hours: hours.sorted { $0.start < $1.start },
                                          since: now.addingTimeInterval(-7 * 86_400), now: now)!
        #expect(s.heldHours == 20 && s.fullHours == 5)
        #expect(s.heldPercent == 80)
        #expect(s.healthSaved > 0 && s.healthSavedPerYear > s.healthSaved)
        #expect(abs(s.heldShare - 0.8) < 0.001)
    }

    @Test func agingIsHigherWhenFull() {
        #expect(LimitSavingsBuilder.agingPerYear(atPercent: 100) > LimitSavingsBuilder.agingPerYear(atPercent: 80))
    }

    @Test func digestWaitsForAWeekAndSummarises() {
        var i = WeeklyDigestBuilder.Input()
        i.now = now
        i.fullWh = 50
        i.hours = (1...24).map { hour($0, plugged: false, pct: 50, min: 15, wh: 5) }    // 120 Wh on battery
            + (25...40).map { hour($0, plugged: true, pct: 80) }
        i.apps = [AppTotal(app: "mds_stores", joules: 300, cpuSeconds: 0, wakeups: 0),
                  AppTotal(app: "Safari", joules: 700, cpuSeconds: 0, wakeups: 0)]
        i.health = [HealthPoint(day: now.addingTimeInterval(-8 * 86_400), health: 0.89, cycles: 440),
                    HealthPoint(day: now, health: 0.88, cycles: 448)]
        i.historyDays = 3
        #expect(WeeklyDigestBuilder.build(i) == nil)
        i.historyDays = 9
        let d = WeeklyDigestBuilder.build(i)!
        #expect(d.headline == "You used 2.4 full charges on battery this week")
        #expect(d.lines.contains("Safari used the most power (70%)"))
        #expect(d.lines.contains("Held below full on the charger for 16 h"))
        #expect(d.lines.contains("Health 88% (-1 this week)"))
        #expect(d.change == nil)   // no previous week yet
    }
}
