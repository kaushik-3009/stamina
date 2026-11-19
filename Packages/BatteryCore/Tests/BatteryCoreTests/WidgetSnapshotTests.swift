import Foundation
import StaminaShared
import Testing

@Suite("WidgetSnapshot")
struct WidgetSnapshotTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func snap(_ mode: WidgetSnapshot.Mode, percent: Int, minutes: Int?, limit: Int = 80) -> WidgetSnapshot {
        WidgetSnapshot(updated: t0, percent: percent, mode: mode, status: "", minutesLeft: minutes,
                       watts: nil, limit: limit, topApps: [])
    }

    @Test func drainsLinearlyOnBattery() {
        let s = snap(.onBattery, percent: 60, minutes: 120)
        #expect(s.projectedPercent(at: t0) == 60)
        #expect(s.projectedPercent(at: t0.addingTimeInterval(60 * 60)) == 30)
        #expect(s.projectedPercent(at: t0.addingTimeInterval(500 * 60)) == 0)
    }

    @Test func chargesTowardLimitAndStops() {
        let s = snap(.charging, percent: 40, minutes: 40)
        #expect(s.projectedPercent(at: t0.addingTimeInterval(20 * 60)) == 60)
        #expect(s.projectedPercent(at: t0.addingTimeInterval(3 * 3600)) == 80)
    }

    @Test func heldStaysPut() {
        #expect(snap(.held, percent: 80, minutes: nil).projectedPercent(at: t0.addingTimeInterval(3600)) == 80)
    }

    @Test func roundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ws-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = WidgetSnapshot.placeholder
        try s.save(to: url)
        let back = try #require(WidgetSnapshot.load(from: url))
        #expect(back.percent == s.percent && back.topApps == s.topApps && abs(back.updated.timeIntervalSince(s.updated)) < 0.001)
    }
}
