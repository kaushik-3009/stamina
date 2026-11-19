import Foundation

/// Ties the readers together: call `tick()` on a timer. Cheap readings (SMC power,
/// battery) are averaged every tick; once per `flushInterval` it samples processes
/// and writes one `PowerSample` plus per-app energy rows.
///
/// Intended cadence: tick every 10 s in the background, every 1 s while the UI is open.
/// Not thread-safe: own it from one actor.
public final class Recorder {
    public let store: HistoryStore
    public let flushInterval: TimeInterval

    private let smc: SMC?
    private let battery = BatteryReader()
    private let processes = ProcessSampler()
    private let gpu = IOReportSampler(groups: ["Energy Model"])

    private var systemW: [Double] = []
    private var batteryW: [Double] = []
    private var adapterW: [Double] = []
    private var gpuJoules = 0.0
    private var gpuSeconds = 0.0
    private var windowStart: Date?

    /// Latest instantaneous readings, for a live UI.
    public private(set) var latest: BatterySnapshot?
    public private(set) var latestSystemWatts: Double?
    public private(set) var latestAdapterWatts: Double?
    public private(set) var latestApps: [AppUsage] = []

    public init(store: HistoryStore, flushInterval: TimeInterval = 60) {
        self.store = store
        self.flushInterval = flushInterval
        self.smc = try? SMC()
        _ = processes.next()
        _ = gpu?.next()
    }

    /// Returns true when a row was written.
    @discardableResult
    public func tick(now: Date = Date()) throws -> Bool {
        if windowStart == nil { windowStart = now }

        // SMC power keys update ~1 Hz; the battery registry only every few seconds.
        let sys = smc?.readIfPresent("PSTR")?.number
        let adapter = smc?.readIfPresent("PDTR")?.number
        let snap = try? battery.snapshot(temperature: smc?.batteryTemperature(), now: now)
        latest = snap
        latestSystemWatts = sys ?? snap?.systemWatts
        if let s = latestSystemWatts { systemW.append(s) }
        latestAdapterWatts = adapter ?? snap.flatMap { $0.systemPowerIn.map { Double($0) / 1000 } }
        if let a = adapter { adapterW.append(a) }
        if let s = snap { batteryW.append(s.batteryWatts) }

        if let (chs, secs) = gpu?.next() {
            gpuJoules += chs.first { $0.name == "GPU Energy" }?.joules ?? 0
            gpuSeconds += secs
        }

        guard let start = windowStart, now.timeIntervalSince(start) >= flushInterval, let snap else { return false }
        try flush(at: now, snapshot: snap)
        return true
    }

    private func flush(at now: Date, snapshot snap: BatterySnapshot) throws {
        let state = SystemStateReader.read()
        let minute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)

        try store.insert(PowerSample(
            time: minute,
            percent: snap.percent,
            isCharging: snap.isCharging,
            externalConnected: snap.externalConnected,
            systemWatts: Self.mean(systemW),
            batteryWatts: Self.mean(batteryW),
            adapterWatts: Self.mean(adapterW),
            temperature: snap.temperature,
            brightness: state.builtInBrightness,
            gpuWatts: gpuSeconds > 0 ? gpuJoules / gpuSeconds : nil,
            externalDisplays: state.externalDisplays,
            lidClosed: state.lidClosed ?? false,
            lowPowerMode: state.lowPowerMode
        ))

        let usage = processes.next()
        let apps = processes.groupByApp(usage)
        latestApps = apps
        try store.insert(apps.compactMap { a in
            guard (a.watts ?? 0) > 0 || a.cpuPercent > 0 else { return nil }
            let interval = usage.first?.interval ?? flushInterval
            return AppEnergy(time: minute, app: a.name, joules: (a.watts ?? 0) * interval,
                             cpuSeconds: a.cpuPercent / 100 * interval,
                             wakeups: Int(a.wakeupsPerSecond * interval))
        })

        systemW.removeAll(keepingCapacity: true)
        batteryW.removeAll(keepingCapacity: true)
        adapterW.removeAll(keepingCapacity: true)
        gpuJoules = 0
        gpuSeconds = 0
        windowStart = now
    }

    static func mean(_ xs: [Double]) -> Double? {
        xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count)
    }
}
