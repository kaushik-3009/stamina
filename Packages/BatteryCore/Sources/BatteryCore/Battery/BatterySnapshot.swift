import Foundation

/// A point-in-time reading of the battery, charger and total system power.
/// Values that macOS doesn't expose on this machine are `nil`.
public struct BatterySnapshot: Sendable, Codable, Equatable {
    public var timestamp: Date

    // Charge
    public var percent: Int                     // user-visible %, 0–100
    public var isCharging: Bool
    public var isFullyCharged: Bool
    public var externalConnected: Bool
    public var notChargingReason: UInt64?       // raw bitfield from ChargerData
    public var slowChargingReason: UInt64?

    // Capacity & health (mAh)
    public var designCapacity: Int?
    public var fullChargeCapacity: Int?
    public var nominalChargeCapacity: Int?
    public var remainingCapacity: Int?
    public var cycleCount: Int
    public var designCycleCount: Int?

    // Electrical
    public var voltage: Int                     // mV
    public var amperage: Int                    // mA, negative = discharging
    public var temperature: Double?             // °C (from SMC on newer macOS)

    // Time estimates from macOS (minutes); nil when macOS reports "unknown"
    public var timeToEmpty: Int?
    public var timeToFull: Int?

    // Charger
    public var adapter: AdapterInfo?

    // System power from PowerTelemetryData (milliwatts)
    public var systemPowerIn: Int?              // power drawn from the adapter
    public var systemLoad: Int?                 // total power the Mac is using
    public var batteryPower: Int?               // power flowing out of the battery

    public init(
        timestamp: Date, percent: Int, isCharging: Bool, isFullyCharged: Bool,
        externalConnected: Bool, notChargingReason: UInt64? = nil, slowChargingReason: UInt64? = nil,
        designCapacity: Int? = nil, fullChargeCapacity: Int? = nil, nominalChargeCapacity: Int? = nil,
        remainingCapacity: Int? = nil, cycleCount: Int, designCycleCount: Int? = nil,
        voltage: Int, amperage: Int, temperature: Double? = nil,
        timeToEmpty: Int? = nil, timeToFull: Int? = nil, adapter: AdapterInfo? = nil,
        systemPowerIn: Int? = nil, systemLoad: Int? = nil, batteryPower: Int? = nil
    ) {
        self.timestamp = timestamp
        self.percent = percent
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.externalConnected = externalConnected
        self.notChargingReason = notChargingReason
        self.slowChargingReason = slowChargingReason
        self.designCapacity = designCapacity
        self.fullChargeCapacity = fullChargeCapacity
        self.nominalChargeCapacity = nominalChargeCapacity
        self.remainingCapacity = remainingCapacity
        self.cycleCount = cycleCount
        self.designCycleCount = designCycleCount
        self.voltage = voltage
        self.amperage = amperage
        self.temperature = temperature
        self.timeToEmpty = timeToEmpty
        self.timeToFull = timeToFull
        self.adapter = adapter
        self.systemPowerIn = systemPowerIn
        self.systemLoad = systemLoad
        self.batteryPower = batteryPower
    }

    /// Battery health as a fraction of design capacity (0–1+).
    /// Uses nominal capacity, which is what macOS shows as "Maximum Capacity".
    public var health: Double? {
        guard let design = designCapacity, design > 0,
              let current = nominalChargeCapacity ?? fullChargeCapacity else { return nil }
        return Double(current) / Double(design)
    }

    /// Power in or out of the battery in watts (V × I). Negative = discharging.
    public var batteryWatts: Double {
        Double(voltage) * Double(amperage) / 1_000_000
    }

    /// Best available figure for what the whole Mac is drawing, in watts.
    public var systemWatts: Double? {
        if let load = systemLoad, load > 0 { return Double(load) / 1000 }
        if !externalConnected, amperage < 0 { return -batteryWatts }
        return nil
    }
}

public struct AdapterInfo: Sendable, Codable, Equatable {
    public var watts: Int?
    public var voltage: Int?          // mV negotiated
    public var current: Int?          // mA negotiated
    public var description: String?
    public var isWireless: Bool
    /// USB-PD profiles the charger offers (voltage mV, max current mA).
    public var profiles: [PDProfile]

    public struct PDProfile: Sendable, Codable, Equatable {
        public var voltage: Int
        public var maxCurrent: Int
        public var watts: Double { Double(voltage) * Double(maxCurrent) / 1_000_000 }
        public init(voltage: Int, maxCurrent: Int) { self.voltage = voltage; self.maxCurrent = maxCurrent }
    }

    public init(watts: Int?, voltage: Int?, current: Int?, description: String?, isWireless: Bool, profiles: [PDProfile]) {
        self.watts = watts; self.voltage = voltage; self.current = current
        self.description = description; self.isWireless = isWireless; self.profiles = profiles
    }
}
