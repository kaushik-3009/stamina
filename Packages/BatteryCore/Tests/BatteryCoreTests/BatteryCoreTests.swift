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
