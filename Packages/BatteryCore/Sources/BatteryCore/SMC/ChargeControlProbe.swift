import Foundation

/// Known SMC keys related to charging, the MagSafe LED and battery temperature.
/// Apple changes these between macOS / firmware versions, so the app probes
/// at startup and enables only what exists. Writes happen in the helper only.
public enum ChargeControlKeys {
    public struct Entry: Sendable {
        public let key: SMCKey
        public let purpose: String
    }

    /// Charging inhibit / adapter control.
    public static let charging: [Entry] = [
        .init(key: "CHTE", purpose: "Charging inhibit (Apple Silicon, macOS 15+ firmware)"),
        .init(key: "CH0B", purpose: "Charging inhibit (older Apple Silicon firmware)"),
        .init(key: "CH0C", purpose: "Charging inhibit (older Apple Silicon firmware)"),
        .init(key: "CHIE", purpose: "Adapter disable / force discharge (newer firmware)"),
        .init(key: "CH0I", purpose: "Adapter disable / force discharge (older firmware)"),
        .init(key: "CH0J", purpose: "Adapter-related (older firmware)"),
        .init(key: "CH0K", purpose: "Adapter-related (older firmware)"),
        .init(key: "CHWA", purpose: "Fixed 80% limit (older Apple Silicon)"),
        .init(key: "BCLM", purpose: "Charge level max (Intel only)"),
    ]

    public static let led: [Entry] = [
        .init(key: "ACLC", purpose: "MagSafe LED control"),
    ]

    public static let temperature: [Entry] = [
        .init(key: "TB0T", purpose: "Battery temperature sensor 0"),
        .init(key: "TB1T", purpose: "Battery temperature sensor 1"),
        .init(key: "TB2T", purpose: "Battery temperature sensor 2"),
    ]

    /// Per-cell voltages (mV), present on the M2 / macOS 27.
    public static let cellVoltage: [Entry] = [
        .init(key: "BC1V", purpose: "Cell 1 voltage (mV)"),
        .init(key: "BC2V", purpose: "Cell 2 voltage (mV)"),
        .init(key: "BC3V", purpose: "Cell 3 voltage (mV)"),
    ]

    public static var all: [Entry] { charging + led + temperature + cellVoltage }
}

public struct ProbeResult: Sendable {
    public let entry: ChargeControlKeys.Entry
    public let value: SMCValue?
    public let error: String?
    public var present: Bool { value != nil }
}

extension SMC {
    public func probeChargeControl() -> [ProbeResult] {
        ChargeControlKeys.all.map { entry in
            do {
                return ProbeResult(entry: entry, value: try read(entry.key), error: nil)
            } catch SMCError.keyNotFound {
                return ProbeResult(entry: entry, value: nil, error: nil)
            } catch {
                return ProbeResult(entry: entry, value: nil, error: "\(error)")
            }
        }
    }

    /// Per-cell voltages in mV, for cell-balance checks. Empty if not exposed.
    public func cellVoltages() -> [Int] {
        ChargeControlKeys.cellVoltage.compactMap { readIfPresent($0.key)?.number.map { Int($0) } }
    }

    /// Average of the battery temperature sensors that exist and read plausibly (°C).
    public func batteryTemperature() -> Double? {
        let temps = ChargeControlKeys.temperature
            .compactMap { readIfPresent($0.key)?.number }
            .filter { $0 > 0 && $0 < 100 }
        guard !temps.isEmpty else { return nil }
        return temps.reduce(0, +) / Double(temps.count)
    }
}
