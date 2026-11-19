import BatteryCore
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
        if popoverOpen {
            // Only apps the user recognises; daemons hold short internal assertions.
            s.keepingAwake = SystemStateReader.assertions().filter {
                ProcessSampler.path(of: $0.pid).flatMap(ProcessSampler.appBundle) != nil
            }
            s.system = SystemStateReader.read()
        }
        state = s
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
