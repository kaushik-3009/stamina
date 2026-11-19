import AppKit
import BatteryCore
import ChargeControl
import Foundation
import Observation

/// Drives the UI from real hardware. Adaptive cadence keeps idle cost tiny:
/// a 10 s tick in the background, 2 s while the popover is open (plus a live
/// per-app sample that only runs while someone is looking).
@MainActor
@Observable
public final class LiveModel {
    public private(set) var state = DashboardState()

    public var popoverOpen = false {
        didSet {
            guard popoverOpen != oldValue else { return }
            if popoverOpen {
                liveSampler = ProcessSampler()
                _ = liveSampler?.next()
                refreshSlowData()
            } else {
                liveSampler = nil
                state.liveApps = []
            }
            schedule()
            tick()
        }
    }

    private let recorder: Recorder?
    private var liveSampler: ProcessSampler?
    private var timer: Timer?
    private var lastSlowRefresh = Date.distantPast
    private var lastRollUp = Date.distantPast
    /// Inputs for the live power breakdown, refreshed with the slow data.
    private var breakdownInput = InsightInput()
    private var profile: UsageProfile?
    private var profileBuilt = Date.distantPast
    private var recentAppWatts = 0.0
    private var sleepStart: (time: Date, percent: Int, plugged: Bool)?
    private var observers: [NSObjectProtocol] = []

    /// Updated by the app from the helper; drives the "Sailing" state and insights.
    public var helperStatus: HelperStatus? {
        didSet { if helperStatus != oldValue { state.helper = helperStatus } }
    }

    public static let backgroundInterval: TimeInterval = 10
    public static let foregroundInterval: TimeInterval = 2

    public init(storeURL: URL? = HistoryStore.defaultURL) {
        do {
            recorder = Recorder(store: try HistoryStore(url: storeURL))
        } catch {
            recorder = nil
            state.error = "History unavailable: \(error)"
        }
        tick()
        refreshSlowData()
        schedule()
        observeSleep()
    }

    // MARK: Sleep tracking (overnight drain)

    private func observeSleep() {
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
    }

    private func willSleep() {
        guard let b = try? BatteryReader().snapshot() else { return }
        sleepStart = (Date(), b.percent, b.externalConnected)
    }

    private func didWake() {
        defer { sleepStart = nil }
        guard let start = sleepStart, let b = try? BatteryReader().snapshot(),
              Date().timeIntervalSince(start.time) > 300 else { return }
        let session = SleepSession(start: start.time, end: Date(), percentStart: start.percent, percentEnd: b.percent,
                                   pluggedIn: start.plugged || b.externalConnected,
                                   wakeReason: SystemStateReader.read().lastWakeReason)
        try? recorder?.store.insert(session)
        refreshSlowData()
    }

    private func schedule() {
        timer?.invalidate()
        let interval = popoverOpen ? Self.foregroundInterval : Self.backgroundInterval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = interval * 0.2   // let the OS coalesce wakeups
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func tick() {
        guard let recorder else { return }
        let wrote = (try? recorder.tick()) ?? false
        var s = state
        s.battery = recorder.latest
        s.systemWatts = recorder.latestSystemWatts
        s.adapterWatts = recorder.latestAdapterWatts

        if let sampler = liveSampler {
            let apps = sampler.groupByApp(sampler.next())
            if !apps.isEmpty { s.liveApps = Self.rows(apps) }
        }
        // Breakdown must use the same instant's total, so recompute every tick.
        breakdownInput.systemWatts = s.systemWatts
        let appWatts = s.liveApps.isEmpty ? recentAppWatts : s.liveApps.reduce(0) { $0 + $1.watts }
        s.breakdown = InsightEngine.breakdown(breakdownInput, liveAppWatts: appWatts)
        state = s

        // History, 24 h totals and the charge limit change slowly.
        if wrote || popoverOpen && Date().timeIntervalSince(lastSlowRefresh) > 30 {
            refreshSlowData()
        }
        if Date().timeIntervalSince(lastRollUp) > 3600 {
            lastRollUp = Date()
            try? recorder.store.rollUp(before: Date().addingTimeInterval(-48 * 3600))
        }
    }

    private func refreshSlowData() {
        guard let store = recorder?.store else { return }
        lastSlowRefresh = Date()
        let since = Date().addingTimeInterval(-24 * 3600)
        var s = state
        s.chargeLimit = NativeChargeLimit.current()
        if let samples = try? store.samples(since: since) {
            s.history = samples.map {
                .init(time: $0.time, percent: $0.percent, charging: $0.isCharging, systemWatts: $0.systemWatts)
            }
        }
        if let totals = try? store.topApps(since: since, limit: 8) {
            let span = max(60, Date().timeIntervalSince(s.history.first?.time ?? since))
            s.dayApps = totals.map { .init(name: $0.app, bundlePath: Self.bundleGuess($0.app), watts: $0.joules / span) }
        }
        // Only apps the user recognises; daemons hold short internal assertions.
        s.keepingAwake = SystemStateReader.assertions().filter {
            ProcessSampler.path(of: $0.pid).flatMap(ProcessSampler.appBundle) != nil
        }
        s.system = SystemStateReader.read()
        computeInsights(&s, store: store)
        computePredictions(&s, store: store)
        state = s
    }

    // MARK: Predictions

    private func computePredictions(_ s: inout DashboardState, store: HistoryStore) {
        let now = Date()
        if now.timeIntervalSince(profileBuilt) > 1800 {
            profileBuilt = now
            profile = (try? store.hourSummaries(since: now.addingTimeInterval(-28 * 86_400))).map { UsageProfile.build($0) }
        }
        guard let b = s.battery else { return }
        let recent = b.externalConnected ? nil
            : (try? store.dischargeWatts(from: now.addingTimeInterval(-900), to: now, minMinutes: 5))?.watts
        s.timeLeft = Predictor.timeToEmpty(battery: b, instantWatts: s.systemWatts, recentWatts: recent,
                                           profile: profile, now: now)
        s.timeToLimit = Predictor.timeToTarget(battery: b, target: s.effectiveLimit)
        if let p = profile {
            s.advice = ChargingAdvisor.advise(profile: p, battery: b, limit: s.effectiveLimit, now: now)
        }
        if let h = b.health {
            try? store.recordHealth(HealthPoint(day: now, health: h, cycles: b.cycleCount))
        }
        s.healthForecast = HealthForecaster.forecast(history: (try? store.healthHistory()) ?? [], current: b, now: now)
    }

    // MARK: Insights

    private func computeInsights(_ s: inout DashboardState, store: HistoryStore) {
        let now = Date()
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let weekAgo = today.addingTimeInterval(-7 * 86_400)

        var i = InsightInput()
        i.now = now
        i.battery = s.battery
        i.systemWatts = s.systemWatts
        i.gpuWatts = (try? store.samples(since: now.addingTimeInterval(-300)))?.last?.gpuWatts
        i.brightness = s.system?.builtInBrightness
        i.lidClosed = s.system?.lidClosed ?? false
        i.lowPowerMode = s.system?.lowPowerMode ?? false
        i.adapterCutByHelper = s.helper?.adapterCut ?? false
        i.keepingAwake = s.keepingAwake

        let window: TimeInterval = 600
        i.recentApps = ((try? store.topApps(from: now.addingTimeInterval(-window), to: now, limit: 5)) ?? [])
            .map { .init(name: $0.app, watts: $0.joules / window) }

        i.todayApps = (try? store.topApps(from: today, to: now, limit: 15)) ?? []
        let first = (try? store.earliestTime()) ?? now
        let baselineDays = max(1, min(7, Int(today.timeIntervalSince(max(first, weekAgo)) / 86_400)))
        if first < today {
            i.baselineAppsPerDay = ((try? store.topApps(from: weekAgo, to: today, limit: 30)) ?? [])
                .map { AppTotal(app: $0.app, joules: $0.joules / Double(baselineDays),
                                cpuSeconds: $0.cpuSeconds / Double(baselineDays), wakeups: $0.wakeups / baselineDays) }
            i.baselineDrain = try? store.dischargeWatts(from: weekAgo, to: today, minMinutes: 120)
        }
        i.todayDrain = try? store.dischargeWatts(from: today, to: now)
        i.lastSleep = (try? store.sleepSessions(since: now.addingTimeInterval(-86_400)))?.last

        s.insights = InsightEngine.insights(i)
        breakdownInput = i
        recentAppWatts = i.recentApps.reduce(0) { $0 + $1.watts }
        let appWatts = s.liveApps.isEmpty ? recentAppWatts : s.liveApps.reduce(0) { $0 + $1.watts }
        s.breakdown = InsightEngine.breakdown(i, liveAppWatts: appWatts)
    }

    private static var bundleCache: [String: String?] = [:]

    /// History stores app names only; find the bundle for its icon.
    static func bundleGuess(_ name: String) -> String? {
        if let hit = bundleCache[name] { return hit }
        let candidates = ["/Applications/\(name).app", "/System/Applications/\(name).app",
                          "/System/Applications/Utilities/\(name).app",
                          NSHomeDirectory() + "/Applications/\(name).app"]
        let found = candidates.first { FileManager.default.fileExists(atPath: $0) }
        bundleCache[name] = found
        return found
    }

    /// Merges same-named entries (e.g. several `claude` CLI processes) and ranks by watts.
    static func rows(_ apps: [AppUsage]) -> [DashboardState.AppRow] {
        var merged: [String: DashboardState.AppRow] = [:]
        for a in apps {
            var r = merged[a.name] ?? .init(name: a.name, bundlePath: a.bundlePath, watts: 0)
            r.watts += a.watts ?? 0
            r.cpuPercent += a.cpuPercent
            if r.bundlePath == nil { r.bundlePath = a.bundlePath }
            merged[a.name] = r
        }
        return merged.values
            .filter { $0.watts > 0.005 || $0.cpuPercent > 0.5 }
            .sorted { $0.watts > $1.watts }
            .prefix(8)
            .map { $0 }
    }
}
