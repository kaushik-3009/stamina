import Foundation
import IOKit

public enum BatteryReaderError: Error, CustomStringConvertible {
    case noBattery
    case propertiesUnavailable(kern_return_t)

    public var description: String {
        switch self {
        case .noBattery: "No AppleSmartBattery service found (desktop Mac?)"
        case .propertiesUnavailable(let kr): "Could not read battery properties (IOKit error \(kr))"
        }
    }
}

/// Reads the AppleSmartBattery IORegistry entry. Cheap (a few hundred µs), no privileges needed.
public struct BatteryReader: Sendable {
    public init() {}

    /// Raw property dictionary, for diagnostics.
    public func rawProperties() throws -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { throw BatteryReaderError.noBattery }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let dict = props?.takeRetainedValue() as? [String: Any] else {
            throw BatteryReaderError.propertiesUnavailable(kr)
        }
        return dict
    }

    public func snapshot(temperature: Double? = nil, now: Date = Date()) throws -> BatterySnapshot {
        try Self.parse(rawProperties(), temperature: temperature, now: now)
    }

    /// Pure parsing step, separated so it can be unit-tested with fixture dictionaries.
    /// Tolerates keys moving between top level and `BatteryData`, which happens across macOS versions.
    public static func parse(_ d: [String: Any], temperature: Double? = nil, now: Date = Date()) -> BatterySnapshot {
        let batteryData = d["BatteryData"] as? [String: Any] ?? [:]
        let charger = d["ChargerData"] as? [String: Any] ?? [:]
        let telemetry = d["PowerTelemetryData"] as? [String: Any] ?? [:]

        func int(_ key: String, in dicts: [[String: Any]]) -> Int? {
            for dict in dicts { if let v = Self.int(dict[key]) { return v } }
            return nil
        }
        let topThenData = [d, batteryData]

        // Temperature: older macOS reports centi-degrees at top level.
        var temp = temperature
        if temp == nil, let raw = int("Temperature", in: topThenData), raw > 0 {
            temp = Double(raw) / 100
        }

        return BatterySnapshot(
            timestamp: now,
            percent: int("CurrentCapacity", in: topThenData) ?? 0,
            isCharging: Self.bool(d["IsCharging"]) ?? Self.bool(charger["IsCharging"]) ?? false,
            isFullyCharged: Self.bool(d["FullyCharged"]) ?? Self.bool(batteryData["FullyCharged"]) ?? false,
            externalConnected: Self.bool(d["ExternalConnected"]) ?? false,
            notChargingReason: Self.uint(charger["NotChargingReason"]),
            slowChargingReason: Self.uint(charger["SlowChargingReason"]),
            designCapacity: int("DesignCapacity", in: [batteryData, d]),
            fullChargeCapacity: int("FullChargeCapacity", in: [batteryData]) ?? int("AppleRawMaxCapacity", in: [d]),
            nominalChargeCapacity: int("NominalChargeCapacity", in: [batteryData, d]),
            remainingCapacity: int("RemainingCapacity", in: [batteryData]) ?? int("AppleRawCurrentCapacity", in: [d]),
            cycleCount: int("CycleCount", in: topThenData) ?? 0,
            designCycleCount: int("DesignCycleCount9C", in: [d]),
            voltage: int("Voltage", in: topThenData) ?? 0,
            amperage: int("InstantAmperage", in: [d]) ?? int("Amperage", in: [d]) ?? 0,
            temperature: temp,
            timeToEmpty: Self.minutes(int("AvgTimeToEmpty", in: topThenData)),
            timeToFull: Self.minutes(int("AvgTimeToFull", in: [d])),
            adapter: (d["AdapterDetails"] as? [String: Any]).flatMap(Self.parseAdapter),
            systemPowerIn: Self.int(telemetry["SystemPowerIn"]),
            systemLoad: Self.int(telemetry["SystemLoad"]),
            batteryPower: Self.int(telemetry["BatteryPower"])
        )
    }

    static func parseAdapter(_ a: [String: Any]) -> AdapterInfo? {
        // An empty dict (or zero watts with no description) means no charger.
        let watts = int(a["Watts"])
        let desc = a["Description"] as? String
        guard (watts ?? 0) > 0 || desc != nil else { return nil }
        let menu = (a["UsbHvcMenu"] as? [[String: Any]]) ?? []
        let profiles = menu.compactMap { p -> AdapterInfo.PDProfile? in
            guard let v = int(p["MaxVoltage"]), let c = int(p["MaxCurrent"]) else { return nil }
            return .init(voltage: v, maxCurrent: c)
        }
        return AdapterInfo(
            watts: watts, voltage: int(a["AdapterVoltage"]), current: int(a["Current"]),
            description: desc, isWireless: bool(a["IsWireless"]) ?? false, profiles: profiles
        )
    }

    // MARK: - Value coercion

    /// IOKit stores signed values (e.g. negative amperage) as 64-bit unsigned bit patterns.
    static func int(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber else { return nil }
        return Int(truncatingIfNeeded: n.int64Value)
    }

    static func uint(_ v: Any?) -> UInt64? {
        guard let n = v as? NSNumber else { return nil }
        return n.uint64Value
    }

    static func bool(_ v: Any?) -> Bool? {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.intValue != 0 }
        return nil
    }

    /// macOS uses 65535 for "still calculating / not applicable".
    static func minutes(_ v: Int?) -> Int? {
        guard let v, v > 0, v < 65535 else { return nil }
        return v
    }
}
