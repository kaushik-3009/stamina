import Foundation
import Testing
@testable import BatteryCore

@Suite("BatteryReader parsing")
struct BatteryReaderTests {
    /// Shape observed on an M2 MacBook Air, macOS 27 (serial removed).
    static var macOS27Fixture: [String: Any] { [
        "CurrentCapacity": 80,
        "MaxCapacity": 100,
        "CycleCount": 446,
        "DesignCycleCount9C": 1000,
        "Voltage": 12348,
        "Amperage": 0,
        "InstantAmperage": 0,
        "IsCharging": false,
        "FullyCharged": false,
        "ExternalConnected": true,
        "AvgTimeToEmpty": 65535,
        "AvgTimeToFull": 65535,
        "BatteryData": [
            "DesignCapacity": 4563,
            "FullChargeCapacity": 3851,
            "NominalChargeCapacity": 3978,
            "RemainingCapacity": 3015,
        ] as [String: Any],
        "ChargerData": ["IsCharging": 0, "NotChargingReason": 16_777_216, "SlowChargingReason": 0],
        "PowerTelemetryData": ["SystemLoad": 17767, "SystemPowerIn": 17767, "BatteryPower": 0],
        "AdapterDetails": [
            "Watts": 65, "AdapterVoltage": 20000, "Current": 3240, "Description": "pd charger",
            "IsWireless": false,
            "UsbHvcMenu": [
                ["Index": 0, "MaxCurrent": 2960, "MaxVoltage": 5000],
                ["Index": 4, "MaxCurrent": 3240, "MaxVoltage": 20000],
            ],
        ] as [String: Any],
    ] }

    @Test func parsesMacOS27Layout() {
        let s = BatteryReader.parse(Self.macOS27Fixture)
        #expect(s.percent == 80)
        #expect(s.cycleCount == 446)
        #expect(s.designCapacity == 4563)
        #expect(s.nominalChargeCapacity == 3978)
        #expect(s.fullChargeCapacity == 3851)
        #expect(s.externalConnected)
        #expect(!s.isCharging)
        #expect(s.notChargingReason == 16_777_216)
        #expect(s.timeToEmpty == nil)          // 65535 = unknown
        #expect(s.systemWatts == 17.767)
        #expect(s.adapter?.watts == 65)
        #expect(s.adapter?.profiles.count == 2)
        #expect(s.adapter?.profiles.last?.watts == 64.8)
        #expect(s.temperature == nil)          // not exposed on macOS 27
        let health = try! #require(s.health)
        #expect(abs(health - 0.8718) < 0.001)
    }

    @Test func negativeAmperageFromUnsignedBitPattern() {
        // IOKit hands back -1500 mA as a huge unsigned number.
        var d = Self.macOS27Fixture
        d["InstantAmperage"] = NSNumber(value: UInt64(bitPattern: -1500))
        d["ExternalConnected"] = false
        d["PowerTelemetryData"] = [String: Any]()
        let s = BatteryReader.parse(d)
        #expect(s.amperage == -1500)
        #expect(abs(s.batteryWatts - (-18.522)) < 0.001)
        #expect(abs((s.systemWatts ?? 0) - 18.522) < 0.001)  // falls back to V×I on battery
    }

    @Test func olderLayoutWithTopLevelTemperature() {
        let d: [String: Any] = [
            "CurrentCapacity": 55, "CycleCount": 10, "Voltage": 12000, "Amperage": 0,
            "ExternalConnected": false, "Temperature": 3050, "DesignCapacity": 5000,
            "AppleRawMaxCapacity": 4800,
        ]
        let s = BatteryReader.parse(d)
        #expect(s.temperature == 30.5)
        #expect(s.designCapacity == 5000)
        #expect(s.fullChargeCapacity == 4800)
        #expect(s.adapter == nil)
    }
}

@Suite("SMC decoding")
struct SMCDecodingTests {
    @Test func keyRoundTrip() {
        let key: SMCKey = "CHTE"
        #expect(key.code == 0x4348_5445)
        #expect(key.description == "CHTE")
        #expect(SMCKey(string: "TOOLONG") == nil)
        #expect(SMCKey(string: "abc") == nil)
    }

    @Test func decodesTypes() {
        #expect(SMCValue(key: "TEST", type: "ui8 ", bytes: [0x2A]).number == 42)
        #expect(SMCValue(key: "TEST", type: "ui32", bytes: [0x01, 0, 0, 0]).number == 1)
        #expect(SMCValue(key: "TEST", type: "sp78", bytes: [0x1E, 0x80]).number == 30.5)
        let f: Float = 31.25
        let fb = withUnsafeBytes(of: f.bitPattern.littleEndian) { Array($0) }
        #expect(SMCValue(key: "TEST", type: "flt ", bytes: fb).number == 31.25)
        #expect(SMCValue(key: "TEST", type: "hex_", bytes: [0xFF]).number == nil)
        #expect(SMCValue(key: "TEST", type: "ui8 ", bytes: [0xAB, 0x01]).hex == "ab01")
    }
}

@Suite("HistoryStore")
struct HistoryStoreTests {
    let base = Date(timeIntervalSince1970: 1_800_000_000)   // on an hour boundary

    @Test func roundTripsSamples() throws {
        let store = try HistoryStore(url: nil)
        let s = PowerSample(time: base, percent: 72, isCharging: false, externalConnected: false,
                            systemWatts: 7.5, batteryWatts: -7.5, temperature: 31.2, brightness: 0.6,
                            externalDisplays: 1)
        try store.insert(s)
        #expect(try store.samples(since: base) == [s])
        #expect(try store.samples(since: base.addingTimeInterval(1)).isEmpty)
    }

    @Test func mergesAppEnergyInSameMinuteAndRanks() throws {
        let store = try HistoryStore(url: nil)
        try store.insert([
            AppEnergy(time: base, app: "Chrome", joules: 30, cpuSeconds: 10, wakeups: 100),
            AppEnergy(time: base, app: "Slack", joules: 5, cpuSeconds: 2, wakeups: 40),
        ])
        try store.insert([AppEnergy(time: base, app: "Chrome", joules: 12, cpuSeconds: 3, wakeups: 10)])
        let top = try store.topApps(since: base)
        #expect(top.map(\.app) == ["Chrome", "Slack"])
        #expect(top[0].joules == 42)
        #expect(top[0].wakeups == 110)
    }

    @Test func rollsUpOldMinutesIntoHours() throws {
        let store = try HistoryStore(url: nil)
        for m in 0..<60 {   // one hour on battery at 6 W
            try store.insert(PowerSample(time: base.addingTimeInterval(Double(m * 60)), percent: 80 - m / 10,
                                         isCharging: false, externalConnected: false, systemWatts: 6, batteryWatts: -6))
            try store.insert([AppEnergy(time: base.addingTimeInterval(Double(m * 60)), app: "Xcode",
                                        joules: 60, cpuSeconds: 30, wakeups: 1)])
        }
        try store.rollUp(before: base.addingTimeInterval(3600))
        #expect(try store.samples(since: base).isEmpty)
        #expect(try store.hourlyCount() == 1)
        let top = try store.topApps(since: base)   // still visible from the hourly table
        #expect(top.first?.app == "Xcode")
        #expect(top.first?.joules == 3600)
    }
}

@Suite("ProcessSampler")
struct ProcessSamplerTests {
    @Test func findsAppBundle() {
        #expect(ProcessSampler.appBundle("/Applications/Google Chrome.app/Contents/Frameworks/x/Helper")
            == "/Applications/Google Chrome.app")
        #expect(ProcessSampler.appBundle("/usr/libexec/powerd") == nil)
    }

    @Test func seesOwnProcess() {
        let s = ProcessSampler()
        _ = s.next()
        var x = 0.0
        for i in 0..<2_000_000 { x += Double(i).squareRoot() }   // burn a little CPU
        #expect(x > 0)
        let usage = s.next()
        #expect(usage.contains { $0.pid == getpid() && $0.cpuSeconds > 0 })
    }
}

@Suite("NativeChargeLimit")
struct NativeChargeLimitTests {
    /// powerd's ChargeCtrlPolicy archive captured on macOS 27 (limit 80%).
    static let archive = Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGoCwwSJCUpLzNVJG51bGzSDQ4PEVpOUy5vYmplY3RzViRjbGFzc6EQgAKAB9kTFBUOFhcYGRobHB0eHyAgHyNWcmVhc29uVW93bmVyWHNvY2xpbWl0VWRyYWluWnRlcm1pbmF0ZWRebm9DaGFyZ2VUb0Z1bGxdaXNFbmRPZkNoYXJnZVV0b2tlboADEaODEFCABgkICAmABF8QEW1hbnVhbENoYXJnZUxpbWl00iYOJyhcTlMudXVpZGJ5dGVzTxAQ8YXQTE4rRJ2Rk5in+6hasIAF0iorLC1aJGNsYXNzbmFtZVgkY2xhc3Nlc1ZOU1VVSUSiLC5YTlNPYmplY3TSKiswMV8QEENoYXJnZUN0cmxQb2xpY3miMi5fEBBDaGFyZ2VDdHJsUG9saWN50iorNDVeTlNNdXRhYmxlQXJyYXmjNDYuV05TQXJyYXkACAARABoAJAApADIANwBJAEwAUQBTAFwAYgBnAHIAeQB7AH0AfwCSAJkAnwCoAK4AuQDIANYA3ADeAOEA4wDlAOYA5wDoAOkA6wD/AQQBEQEkASYBKwE2AT8BRgFJAVIBVwFqAW0BgAGFAZQBmAAAAAAAAAIBAAAAAAAAADcAAAAAAAAAAAAAAAAAAAGg")!

    @Test func parsesPowerdPolicy() {
        let lim = NativeChargeLimit.parse(archive: Self.archive)
        #expect(lim == NativeChargeLimit(limit: 80, reason: "manualChargeLimit"))
    }

    @Test func garbageIsNil() {
        #expect(NativeChargeLimit.parse(archive: Data("nope".utf8)) == nil)
    }
}
