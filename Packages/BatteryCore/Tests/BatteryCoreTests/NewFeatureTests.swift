import Foundation
import Testing
@testable import BatteryCore

@Suite("Charger check")
struct ChargerCheckTests {
    func adapter(_ w: Int, top: (Int, Int)?, pd: Bool = true) -> AdapterInfo {
        AdapterInfo(watts: w, voltage: top?.0, current: top?.1, description: pd ? "pd charger" : "usb charger",
                    isWireless: false, profiles: top.map { [.init(voltage: 5000, maxCurrent: 3000), .init(voltage: $0.0, maxCurrent: $0.1)] } ?? [])
    }

    @Test func goodCharger() {
        let c = ChargerCheck.evaluate(adapter: adapter(65, top: (20000, 3250)), systemWatts: 12, peakAdapterWatts: 48)
        #expect(c?.verdict == .good)
        #expect(c?.detail.contains("48 W") == true)
    }

    @Test func cableCappedAt60() {
        #expect(ChargerCheck.evaluate(adapter: adapter(60, top: (20000, 3000)), systemWatts: 10, peakAdapterWatts: nil)?.verdict == .cableLimit)
    }

    @Test func phoneCharger() {
        #expect(ChargerCheck.evaluate(adapter: adapter(18, top: (9000, 2000)), systemWatts: 8, peakAdapterWatts: nil)?.verdict == .phoneCharger)
    }

    @Test func cantKeepUpWinsButNotWhileCut() {
        let a = adapter(30, top: (20000, 1500))
        #expect(ChargerCheck.evaluate(adapter: a, systemWatts: 35, peakAdapterWatts: nil)?.verdict == .cantKeepUp)
        #expect(ChargerCheck.evaluate(adapter: a, systemWatts: 35, peakAdapterWatts: nil, adapterCut: true)?.verdict == .good)
    }

    @Test func notPD() {
        #expect(ChargerCheck.evaluate(adapter: adapter(10, top: nil, pd: false), systemWatts: 5, peakAdapterWatts: nil)?.verdict == .notPD)
    }

    @Test func noAdapter() {
        #expect(ChargerCheck.evaluate(adapter: nil, systemWatts: 5, peakAdapterWatts: nil) == nil)
    }
}

@Suite("Accessory batteries")
struct DeviceBatteryTests {
    @Test func parsesProfiler() throws {
        let json = """
        {"SPBluetoothDataType":[{"controller_properties":{},"device_connected":[
          {"Kaushik's AirPods Pro":{"device_address":"x","device_batteryLevelLeft":"90%","device_batteryLevelRight":"85%","device_batteryLevelCase":"40%","device_minorType":"Headphones"}},
          {"Magic Mouse":{"device_batteryLevelMain":"62%","device_minorType":"Mouse"}},
          {"Some Speaker":{"device_minorType":"Speaker"}}
        ],"device_not_connected":[{"Old Keyboard":{"device_batteryLevelMain":"10%"}}]}]}
        """
        let d = DeviceBatteries.parseProfiler(Data(json.utf8))
        #expect(d.count == 2)
        let pods = try #require(d.first { $0.kind == .headphones })
        #expect(pods.percent == 85)
        #expect(pods.parts.map(\.label) == ["Left", "Right", "Case"])
        #expect(d.first { $0.kind == .mouse }?.percent == 62)
    }

    @Test func mergePrefersHID() {
        let hid = [DeviceBattery(name: "Magic Mouse", kind: .mouse, percent: 63)]
        let bt = [DeviceBattery(name: "Magic Mouse", kind: .mouse, percent: 60),
                  DeviceBattery(name: "AirPods", kind: .headphones, percent: 80)]
        let m = DeviceBatteries.merge(hid: hid, bluetooth: bt)
        #expect(m.map(\.percent) == [63, 80])
    }

    @Test func garbageIsEmpty() {
        #expect(DeviceBatteries.parseProfiler(Data("nope".utf8)).isEmpty)
    }
}

@Suite("App detail and export")
struct AppDetailTests {
    @Test func buildsWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)   // 2023-11-14 22:13 UTC
        let today = cal.startOfDay(for: now)
        let h1 = today.addingTimeInterval(10 * 3600), h2 = today.addingTimeInterval(-86_400 + 14 * 3600)
        let hours = [AppHour(start: h1, joules: 3600 * 2, cpuSeconds: 600, wakeups: 100),
                     AppHour(start: h2, joules: 3600, cpuSeconds: 300, wakeups: 50)]
        let context = [HourDetail(start: h1, minutes: 60, batteryMinutes: 30, chargingMinutes: 0, avgPercent: 70,
                                  minPercent: 60, maxPercent: 80, dischargeWh: 5, brightness: 0.5)]
        let d = AppDetail.build(name: "Zed", hours: hours, context: context, allAppsJoules: 3600 * 30, now: now, calendar: cal)
        #expect(d.days.count == 7)
        #expect(d.days.last?.wh == 2)
        #expect(d.days.last?.batteryWh == 1)
        #expect(abs(d.totalWh - 3) < 1e-9)
        #expect(abs(d.share - 0.1) < 1e-9)
        #expect(d.activeHours == 2)
        #expect(d.busiestHour == 10)
    }

    @Test func storeAppHoursAndCSV() throws {
        let store = try HistoryStore(url: nil)
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        try store.insert([AppEnergy(time: t, app: "Zed", joules: 10, cpuSeconds: 1, wakeups: 3),
                          AppEnergy(time: t.addingTimeInterval(60), app: "Zed", joules: 5, cpuSeconds: 1, wakeups: 1),
                          AppEnergy(time: t, app: "Other, Inc", joules: 50, cpuSeconds: 1, wakeups: 1)])
        let hours = try store.appHours("Zed", since: t.addingTimeInterval(-3600))
        #expect(hours.count == 1)
        #expect(abs(hours[0].joules - 15) < 0.01)
        let csv = CSVExport.apps(try store.topApps(since: t.addingTimeInterval(-3600)))
        #expect(csv.hasPrefix("app,energy_wh"))
        #expect(csv.contains("\"Other, Inc\""))
    }
}
