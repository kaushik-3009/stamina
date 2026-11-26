import Foundation
import Testing
@testable import BatteryCore

struct UnplugPatternTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
        // 2026-11-02 is a Monday.
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
    }

    @Test func learnsWeekdayMornings() {
        var u: [Date] = []
        for week in 0..<4 {
            for wd in 0..<5 { u.append(at(2 + week * 7 + wd, 8, 20 + (wd * 7 + week * 5) % 25)) }
            u.append(at(2 + week * 7 + 2, 14, 0))       // a later unplug that day: ignored
            u.append(at(2 + week * 7 + 5, 11, week * 40 % 60))  // Saturdays all over the place
        }
        let p = UnplugPattern.learn(unplugs: u, now: at(30, 12, 0), calendar: cal)
        #expect(p?.weekdays == [2, 3, 4, 5, 6])
        #expect(p.map { $0.readyHour * 60 + $0.readyMinute <= 8 * 60 + 20 } == true)
        #expect(p?.summary.hasSuffix("on weekdays") == true)
    }

    @Test func noPatternFromScatteredUnplugs() {
        let u = (0..<20).map { at(2 + $0, 6 + ($0 * 5) % 14, 0) }
        #expect(UnplugPattern.learn(unplugs: u, now: at(30, 12, 0), calendar: cal) == nil)
    }
}
