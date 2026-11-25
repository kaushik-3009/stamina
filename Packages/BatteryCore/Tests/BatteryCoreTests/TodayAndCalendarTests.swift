import BatteryCore
import Foundation
import Testing

@Suite("Today vs usual, calendar and keyboard advice")
struct TodayAndCalendarTests {
    let day0 = Date(timeIntervalSince1970: 1_793_000_000)

    func hour(_ start: Date, battery: Int = 60, wh: Double, brightness: Double?) -> HourDetail {
        HourDetail(start: start, minutes: 60, batteryMinutes: battery, chargingMinutes: 0, avgPercent: 60,
                   minPercent: 50, maxPercent: 70, dischargeWh: wh, brightness: brightness)
    }

    @Test func comparesPerAwakeHour() throws {
        var i = TodayDiffBuilder.Input(); i.historyDays = 10
        // A week of 8 h days at 6 W, 50 % brightness.
        i.baselineHours = (0..<56).map { hour(day0.addingTimeInterval(Double($0) * 3600), wh: 6, brightness: 0.5) }
        // Two hours today at 9 W, 90 % brightness: only a quarter of a usual day, still compared fairly.
        i.todayHours = (0..<2).map { hour(day0.addingTimeInterval(Double(200 + $0) * 3600), wh: 9, brightness: 0.9) }
        let baseSec = 56.0 * 3600, todaySec = 2.0 * 3600
        i.baselineApps = [AppTotal(app: "Slack", joules: 0.3 * baseSec, cpuSeconds: 0, wakeups: 0),
                          AppTotal(app: "Xcode", joules: 1.2 * baseSec, cpuSeconds: 0, wakeups: 0)]
        i.todayApps = [AppTotal(app: "Slack", joules: 1.0 * todaySec, cpuSeconds: 0, wakeups: 0),
                       AppTotal(app: "Zoom", joules: 1.5 * todaySec, cpuSeconds: 0, wakeups: 0),
                       AppTotal(app: "Xcode", joules: 0.1 * todaySec, cpuSeconds: 0, wakeups: 0)]
        let d = try #require(TodayDiffBuilder.build(i))
        #expect(d.headline == "Draining 50% faster than usual")
        let ids = Set(d.lines.map(\.id))
        #expect(ids.contains("brightness"))
        #expect(ids.contains("app-Slack"))
        #expect(ids.contains("new-Zoom"))
        #expect(ids.contains("quiet-Xcode"))
        #expect(d.lines.first?.id == "brightness" || d.lines.first?.id == "new-Zoom")   // biggest watts first
    }

    @Test func needsEnoughData() {
        var i = TodayDiffBuilder.Input(); i.historyDays = 10
        i.todayHours = [hour(day0, wh: 5, brightness: 0.5)]
        #expect(TodayDiffBuilder.build(i) == nil)
    }

    @Test func sleepDrainStandsOut() throws {
        var i = TodayDiffBuilder.Input(); i.historyDays = 10
        i.baselineHours = (0..<56).map { hour(day0.addingTimeInterval(Double($0) * 3600), wh: 6, brightness: nil) }
        i.todayHours = (0..<2).map { hour(day0.addingTimeInterval(Double(200 + $0) * 3600), wh: 6, brightness: nil) }
        func sleep(_ d: Int, lost: Int) -> SleepSession {
            let s = day0.addingTimeInterval(Double(d) * 86_400)
            return SleepSession(start: s, end: s.addingTimeInterval(8 * 3600), percentStart: 80,
                                percentEnd: 80 - lost, pluggedIn: false, wakeReason: d == 9 ? "Bluetooth" : nil)
        }
        i.earlierSleeps = [sleep(1, lost: 2), sleep(2, lost: 2), sleep(3, lost: 3)]
        i.lastSleep = sleep(9, lost: 16)
        let d = try #require(TodayDiffBuilder.build(i))
        let line = try #require(d.lines.first { $0.id == "sleep" })
        #expect(line.detail.contains("Bluetooth"))
        #expect(d.headline == "A typical day so far")
    }

    // MARK: Calendar

    func battery(_ pct: Int, plugged: Bool = false) -> BatterySnapshot {
        BatterySnapshot(timestamp: day0, percent: pct, isCharging: false, isFullyCharged: false,
                        externalConnected: plugged, cycleCount: 100, voltage: 12000, amperage: 0)
    }

    @Test func findsTravel() {
        let now = day0
        let events = [
            CalendarEvent(title: "Standup", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(4500)),
            CalendarEvent(title: "Flight to SFO", start: now.addingTimeInterval(10 * 3600), end: now.addingTimeInterval(16 * 3600)),
        ]
        #expect(CalendarAdvisor.awayEvent(events, now: now)?.title == "Flight to SFO")
        // A long event somewhere else counts; a short one or an all-day one does not.
        let offsite = [CalendarEvent(title: "Design review", start: now.addingTimeInterval(7200),
                                     end: now.addingTimeInterval(7200 + 4 * 3600), location: "HQ, Room 4")]
        #expect(CalendarAdvisor.awayEvent(offsite, now: now)?.title == "Design review")
        let short = [CalendarEvent(title: "Lunch", start: now.addingTimeInterval(7200),
                                   end: now.addingTimeInterval(7200 + 3600), location: "Cafe")]
        #expect(CalendarAdvisor.awayEvent(short, now: now) == nil)
        // Too soon or too far away.
        let soon = [CalendarEvent(title: "Flight", start: now.addingTimeInterval(600), end: now.addingTimeInterval(9000))]
        #expect(CalendarAdvisor.awayEvent(soon, now: now) == nil)
    }

    @Test func calendarInsightOffersTopUp() throws {
        var i = InsightInput()
        i.now = day0
        i.battery = battery(78, plugged: true)
        i.limit = 80
        let start = day0.addingTimeInterval(9 * 3600)
        i.events = [CalendarEvent(title: "Train to Boston", start: start, end: start.addingTimeInterval(4 * 3600))]
        let insight = try #require(InsightEngine.insights(i).first { $0.id == "calendar-topup" })
        #expect(insight.action == .topUp(target: 100, until: start))
        #expect(insight.title.contains("Train to Boston"))
    }

    @Test func keyboardTipOnlyOnBattery() {
        var i = InsightInput()
        i.battery = battery(60)
        i.systemWatts = 6
        i.keyboard = .init(brightness: 0.8, auto: true, idleDimSeconds: 0, suppressed: false)
        #expect(InsightEngine.insights(i).first { $0.id == "keyboard-light" }?.action == .keyboardLightOff)
        i.battery = battery(60, plugged: true)
        #expect(!InsightEngine.insights(i).contains { $0.id == "keyboard-light" })
        i.battery = battery(60)
        i.keyboard?.suppressed = true
        #expect(!InsightEngine.insights(i).contains { $0.id == "keyboard-light" })
    }
}
