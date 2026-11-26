import AppKit
import BatteryCore
import ChargeControl
import Foundation
import Observation
import Licensing
import StaminaShared
import WidgetKit

/// Drives the UI from real hardware. Adaptive cadence keeps idle cost tiny:
/// a 10 s tick in the background, 2 s while the popover is open (plus a live
/// per-app sample that only runs while someone is looking).
@MainActor
@Observable
public final class LiveModel {
    public private(set) var state = DashboardState() { didSet { syncMenuBar() } }
    /// What the menu bar label draws from; only reassigned when the label would change.
    public private(set) var menuBarState = DashboardState()
    private var menuBarSignature = ""

    private func syncMenuBar() {
        let style = UserDefaults.standard.string(forKey: SettingsKeys.menuBarStyle).flatMap(MenuBarStyle.init) ?? .percent
        let sig = MenuBarLabel.signature(state, style: style)
        guard sig != menuBarSignature else { return }
        menuBarSignature = sig
        menuBarState = state
    }

    public var popoverOpen = false {
        didSet { if popoverOpen != oldValue { lookingChanged(wasLooking: oldValue || windowOpen) } }
    }
    /// The full Stamina window is open (samples like the popover).
    public var windowOpen = false {
        didSet { if windowOpen != oldValue { lookingChanged(wasLooking: oldValue || popoverOpen) } }
    }
    private var looking: Bool { popoverOpen || windowOpen }

    private func lookingChanged(wasLooking: Bool) {
        if looking != wasLooking {
            if looking {
                liveSampler = ProcessSampler()
                _ = liveSampler?.next()
                refreshSlowData()
            } else {
                liveSampler = nil
                state.liveApps = []
                smoothedWatts = [:]
            }
        }
        schedule()
        tick()
    }

    private let recorder: Recorder?
    private var liveSampler: ProcessSampler?
    private var timer: Timer?
    private var lastSlowRefresh = Date.distantPast
    private var lastRollUp = Date.distantPast
    private var lastWidget: (snapshot: WidgetSnapshot, reloaded: Date)?
    /// Inputs for the live power breakdown, refreshed with the slow data.
    private var breakdownInput = InsightInput()
    private var profile: UsageProfile?
    private var profileBuilt = Date.distantPast
    private var recentAppWatts = 0.0
    private var smoothedWatts: [String: Double] = [:]
    private var reportBuilt = Date.distantPast
    private var weekAppsBuilt = Date.distantPast
    private var planChecked = (at: Date.distantPast, pro: false)

    /// Licence check, cached for a minute (it reads a file).
    private var isPro: Bool {
        if Date().timeIntervalSince(planChecked.at) > 60 { planChecked = (Date(), LicenseStore().plan().isPro) }
        return planChecked.pro
    }
    private var sleepStart: (time: Date, percent: Int, plugged: Bool)?
    private let usage = UsageTracker()
    private var observers: [NSObjectProtocol] = []

    /// Updated by the app from the helper; drives the "Sailing" state and insights.
    public var helperStatus: HelperStatus? {
        didSet { if helperStatus != oldValue { state.helper = helperStatus } }
    }

    public static let backgroundInterval: TimeInterval = 10
    public static let foregroundInterval: TimeInterval = 2

    public init(storeURL: URL? = HistoryStore.defaultURL) {
        ScreenCalibration.load()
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
        backfillWakes()
    }

    /// Sleeps recorded before Stamina read the sleep log: fill in their background wakes.
    private func backfillWakes() {
        guard let store = recorder?.store,
              let recent = try? store.sleepSessions(since: Date().addingTimeInterval(-3 * 86_400)) else { return }
        let missing = recent.filter { $0.darkWakes == 0 && $0.hours >= 1 }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .background) { [weak self] in
            var filled: [SleepSession] = []
            guard let log = SleepLog.readText() else { return }
            for var s in missing {
                let sum = SleepLog.summarize(log, from: s.start, to: s.end)
                guard sum.darkWakes > 0 else { continue }
                s.darkWakes = sum.darkWakes; s.darkSeconds = sum.seconds; s.wakeCause = sum.mainCause
                filled.append(s)
            }
            guard !filled.isEmpty else { return }
            let done = filled
            await MainActor.run {
                for s in done { try? self?.recorder?.store.insert(s) }
                self?.refreshSlowData()
            }
        }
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
        sleepStart = (Date(), b.percent, b.externalConnected || state.isPluggedIn)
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
        // The sleep log is a few MB: read it off the main thread, then fill in the wakes.
        Task.detached(priority: .utility) { [weak self] in
            guard let log = SleepLog.read(from: session.start, to: session.end) else { return }
            var s = session
            s.darkWakes = log.darkWakes
            s.darkSeconds = log.seconds
            s.wakeCause = log.mainCause
            await MainActor.run {
                try? self?.recorder?.store.insert(s)
                self?.refreshSlowData()
            }
        }
    }

    private func schedule() {
        timer?.invalidate()
        let interval = looking ? Self.foregroundInterval : Self.backgroundInterval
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
            if !apps.isEmpty { s.liveApps = smooth(Self.rows(apps)) }
        }
        // Breakdown must use the same instant's total, so recompute every tick.
        breakdownInput.systemWatts = s.systemWatts
        let appWatts = s.liveApps.isEmpty ? recentAppWatts : s.liveApps.reduce(0) { $0 + $1.watts }
        s.breakdown = InsightEngine.breakdown(breakdownInput, liveAppWatts: appWatts)
        state = s
        usage.tick(battery: s.battery, adapterWatts: s.adapterWatts, store: recorder.store)

        // History, 24 h totals and the charge limit change slowly.
        if wrote || looking && Date().timeIntervalSince(lastSlowRefresh) > 30 {
            refreshSlowData()
        }
        publishWidget()
        Notifier.shared.check(state, isPro: isPro)
        if state.battery != nil { KeyboardAutomation.shared.update(onBattery: !state.isPluggedIn, allowed: isPro) }
        if Date().timeIntervalSince(lastRollUp) > 3600 {
            lastRollUp = Date()
            try? recorder.store.rollUp(before: Date().addingTimeInterval(-48 * 3600))
        }
    }

    // MARK: Widget

    /// Writes the widget snapshot when its content changed, and asks WidgetKit
    /// to reload sparingly (reloads are budgeted by the system, ~40–70 a day).
    private func publishWidget() {
        guard var snap = Self.widgetSnapshot(state, isPro: isPro) else { return }
        let now = Date()
        snap.topApps = snap.topApps.map { app in
            var a = app
            a.icon = Self.exportIcon(name: app.name, bundlePath: state.liveApps.first { $0.name == app.name }?.bundlePath
                                     ?? state.dayApps.first { $0.name == app.name }?.bundlePath)
            return a
        }
        let last = lastWidget
        if let last, last.snapshot.sameContent(as: snap), now.timeIntervalSince(last.snapshot.updated) < 600 { return }
        try? snap.save()

        let sinceReload = now.timeIntervalSince(last?.reloaded ?? .distantPast)
        let structural = last == nil || last!.snapshot.mode != snap.mode || last!.snapshot.limit != snap.limit
        let drift = abs((last?.snapshot.percent ?? -10) - snap.percent)
        let reload = structural || (drift >= 2 && sinceReload > 120) || sinceReload > 15 * 60
        if reload { WidgetCenter.shared.reloadAllTimelines() }
        lastWidget = (snap, reload ? now : (last?.reloaded ?? now))
    }

    static func widgetSnapshot(_ s: DashboardState, isPro: Bool) -> WidgetSnapshot? {
        guard let b = s.battery else { return nil }
        let mode: WidgetSnapshot.Mode = switch s.mode {
        case .charging: .charging
        case .onBattery: .onBattery
        case .holding: .held
        case .full: .full
        case .sailing: .sailing
        }
        let minutes: Int? = switch s.mode {
        case .onBattery: s.timeLeft?.minutes ?? b.timeToEmpty
        case .charging: s.timeToLimit ?? b.timeToFull
        default: nil
        }
        let apps = (s.liveApps.isEmpty ? s.dayApps : s.liveApps).filter { $0.watts >= 0.05 }.prefix(5)
        // ~15-minute buckets keep the file small and the chart smooth.
        var buckets: [Int: WidgetSnapshot.Point] = [:]
        for h in s.history { buckets[Int(h.time.timeIntervalSince1970 / 900)] = .init(t: h.time, p: h.percent) }
        let history = buckets.keys.sorted().compactMap { buckets[$0] }
        var snap = WidgetSnapshot(updated: Date(), percent: b.percent, mode: mode, status: s.statusLine,
                              minutesLeft: minutes, watts: s.systemWatts, limit: s.effectiveLimit,
                              topApps: apps.map { .init(name: $0.name, watts: $0.watts) },
                              health: b.health, cycles: b.cycleCount, temperature: b.temperature,
                              adapterWatts: s.adapterWatts,
                              insight: isPro ? s.insights.first(where: { $0.severity != .info })?.title : nil,
                              history: history.isEmpty ? nil : history)
        // Weekly numbers, once there's something to say.
        if let held = s.limitSavings?.heldHours ?? s.weeklyDigest?.savings?.heldHours, held >= 1 || s.weeklyDigest != nil {
            let d = s.weeklyDigest
            snap.week = .init(heldHours: d?.savings?.heldHours ?? held, charges: d?.charges,
                              macWh: d.map(\.macWh).flatMap { $0 >= 1 ? $0 : nil },
                              topApp: d?.topApps.first.map { SystemTasks.displayName($0.name) })
        }
        return snap
    }

    /// Saves a 64 px PNG of an app's icon where the sandboxed widget can read it.
    static func exportIcon(name: String, bundlePath: String?) -> String? {
        guard let bundlePath, FileManager.default.fileExists(atPath: bundlePath) else { return nil }
        let file = name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined() + ".png"
        guard !file.isEmpty else { return nil }
        let url = WidgetSnapshot.iconURL(file)
        if FileManager.default.fileExists(atPath: url.path) { return file }
        let icon = NSWorkspace.shared.icon(forFile: bundlePath)
        let size = NSSize(width: 64, height: 64)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? png.write(to: url)) != nil ? file : nil
    }

    /// Rebuild the two-week report now (the Report window calls this when it opens).
    public func refreshReport() {
        reportBuilt = .distantPast
        refreshSlowData()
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
            let peak = samples.compactMap(\.adapterWatts).max()
            s.chargerCheck = s.isPluggedIn
                ? ChargerCheck.evaluate(adapter: s.battery?.adapter, systemWatts: s.systemWatts,
                                        peakAdapterWatts: peak.flatMap { $0 > 1 ? $0 : nil },
                                        adapterCut: s.helper?.adapterCut ?? false)
                : nil
        }
        s.devices = DeviceBatteries.merge(hid: DeviceBatteries.readHID(), bluetooth: bluetoothDevices)
        if looking, Date().timeIntervalSince(bluetoothRead) > 300 { readBluetoothDevices() }
        if let totals = try? store.topApps(since: since, limit: 25) {
            let span = max(60, Date().timeIntervalSince(s.history.first?.time ?? since))
            let focus = (try? store.focusSeconds(from: since, to: Date())) ?? [:]
            s.dayApps = totals.map {
                var row = DashboardState.AppRow(name: $0.app, bundlePath: Self.bundleGuess($0.app), watts: $0.joules / span,
                                                energyWh: $0.joules / 3600)
                row.hoursUsed = focus[$0.app].map { Double($0) / 3600 }
                return row
            }
        }
        if looking, Date().timeIntervalSince(weekAppsBuilt) > 600 || s.weekApps.isEmpty {
            weekAppsBuilt = Date()
            let weekStart = Date().addingTimeInterval(-7 * 86_400)
            let first = max(weekStart, ((try? store.earliestTime()) ?? nil) ?? weekStart)
            let span = max(60, Date().timeIntervalSince(first))
            let focus = (try? store.focusSeconds(from: weekStart, to: Date())) ?? [:]
            s.weekApps = ((try? store.topApps(since: weekStart, limit: 25)) ?? []).map {
                var row = DashboardState.AppRow(name: $0.app, bundlePath: Self.bundleGuess($0.app), watts: $0.joules / span,
                                                energyWh: $0.joules / 3600)
                row.hoursUsed = focus[$0.app].map { Double($0) / 3600 }
                return row
            }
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
        if looking {
            s.healthHistory = (try? store.healthHistory()) ?? []
            s.chargers = (try? store.chargers()) ?? []
        }
        s.limitSince = Self.trackLimitSince(s.effectiveLimit, now: now, historyStart: (try? store.earliestTime()) ?? nil)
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
        i.keyboard = KeyboardBacklight.shared.read()
        i.events = CalendarReader.shared.upcoming(now: now)

        let window: TimeInterval = 600
        let recent = (try? store.topApps(from: now.addingTimeInterval(-window), to: now, limit: 15)) ?? []
        s.recentApps = recent.map { .init(name: $0.app, watts: $0.joules / window) }
        i.recentApps = recent.prefix(5).map { .init(name: $0.app, watts: $0.joules / window) }

        i.todayApps = (try? store.topApps(from: today, to: now, limit: 15)) ?? []
        let first = (try? store.earliestTime()) ?? now
        i.historyDays = now.timeIntervalSince(first) / 86_400
        s.historyDays = i.historyDays
        i.fullWh = s.battery.flatMap(Predictor.fullWh)
        i.devices = s.devices
        i.chargerVerdict = s.isPluggedIn ? s.chargerCheck?.verdict : nil
        let baselineDays = max(1, min(7, Int(today.timeIntervalSince(max(first, weekAgo)) / 86_400)))
        if first < today {
            i.baselineAppsPerDay = ((try? store.topApps(from: weekAgo, to: today, limit: 30)) ?? [])
                .map { AppTotal(app: $0.app, joules: $0.joules / Double(baselineDays),
                                cpuSeconds: $0.cpuSeconds / Double(baselineDays), wakeups: $0.wakeups / baselineDays) }
            i.baselineDrain = try? store.dischargeWatts(from: weekAgo, to: today, minMinutes: 120)
        }
        i.todayDrain = try? store.dischargeWatts(from: today, to: now)
        i.lastSleep = (try? store.sleepSessions(since: now.addingTimeInterval(-86_400)))?.last
        i.limit = s.effectiveLimit

        // Two-week patterns: recomputed every 10 minutes (hundreds of rows, cheap but not free).
        if now.timeIntervalSince(reportBuilt) > 600 || s.report == nil {
            reportBuilt = now
            let since = now.addingTimeInterval(-14 * 86_400)
            s.report = ReportBuilder.build(hours: (try? store.hourDetails(since: since)) ?? [],
                                           apps: (try? store.topApps(from: since, to: now, limit: 12)) ?? [],
                                           health: (try? store.healthHistory()) ?? [],
                                           fullWh: s.battery.flatMap(Predictor.fullWh), now: now)
        }
        i.report = s.report

        // Limit savings and the weekly digest: on the same 10-minute rhythm as the report.
        if now.timeIntervalSince(digestBuilt) > 600 || (s.limitSavings == nil && s.weeklyDigest == nil) {
            digestBuilt = now
            let month = (try? store.hourDetails(since: now.addingTimeInterval(-30 * 86_400))) ?? []
            s.limitSavings = LimitSavingsBuilder.build(hours: month, since: now.addingTimeInterval(-30 * 86_400), now: now)
            var d = WeeklyDigestBuilder.Input()
            d.now = now
            d.hours = month.filter { $0.start >= now.addingTimeInterval(-14 * 86_400) }
            d.apps = (try? store.topApps(from: now.addingTimeInterval(-7 * 86_400), to: now, limit: 10)) ?? []
            d.health = (try? store.healthHistory()) ?? []
            d.fullWh = i.fullWh
            d.historyDays = i.historyDays
            s.weeklyDigest = WeeklyDigestBuilder.build(d)
            let weekAgoNow = now.addingTimeInterval(-7 * 86_400)
            unplugPattern = UnplugPattern.learn(unplugs: (try? store.unplugs(since: now.addingTimeInterval(-28 * 86_400))) ?? [],
                                                now: now)
            useCosts = AppUseCost.build(apps: (try? store.topApps(from: weekAgoNow, to: now, limit: 60)) ?? [],
                                        focusSeconds: (try? store.focusSeconds(from: weekAgoNow, to: now)) ?? [:])
        }
        i.useCosts = useCosts
        i.unplugPattern = unplugPattern
        i.topUpScheduled = s.helper?.config.topUp != nil

        // What's different today: today vs the previous week, per awake hour.
        if now.timeIntervalSince(todayDiffBuilt) > 600 || s.todayDiff == nil {
            todayDiffBuilt = now
            var d = TodayDiffBuilder.Input()
            let hours = (try? store.hourDetails(since: weekAgo)) ?? []
            d.todayHours = hours.filter { $0.start >= today }
            d.baselineHours = hours.filter { $0.start < today }
            d.todayApps = i.todayApps
            d.baselineApps = (try? store.topApps(from: weekAgo, to: today, limit: 30)) ?? []
            let sleeps = (try? store.sleepSessions(since: now.addingTimeInterval(-14 * 86_400))) ?? []
            d.lastSleep = sleeps.last
            d.earlierSleeps = Array(sleeps.dropLast())
            d.historyDays = i.historyDays
            s.todayDiff = TodayDiffBuilder.build(d)
        }
        i.todayMacWatts = s.todayDiff?.todayMacWatts
        i.usualMacWatts = s.todayDiff?.usualMacWatts

        // Real apps (with a bundle) drawing power but showing no windows.
        let windowed = WindowList.appsWithWindows()
        i.backgroundApps = i.recentApps.filter { app in
            app.name != "Stamina" && !windowed.contains(app.name) && Self.bundleGuess(app.name) != nil
        }

        s.insights = InsightEngine.insights(i)
        breakdownInput = i
        recentAppWatts = i.recentApps.reduce(0) { $0 + $1.watts }
        let appWatts = s.liveApps.isEmpty ? recentAppWatts : s.liveApps.reduce(0) { $0 + $1.watts }
        s.breakdown = InsightEngine.breakdown(i, liveAppWatts: appWatts)
    }

    /// When the charge limit was first turned on (and has stayed on).
    /// A limit already on before this was tracked has no known start, so no marker.
    static func trackLimitSince(_ limit: Int, now: Date, historyStart: Date?) -> Date? {
        let key = "limitOnSince", d = UserDefaults.standard
        if limit >= 100 { d.set(Date.distantFuture, forKey: key); return nil }
        let stored = d.object(forKey: key) as? Date
        if let t = stored, t != .distantFuture { return t == .distantPast ? nil : t }
        // Never seen before on a Mac with older history: unknown start.
        let unknown = stored == nil && (historyStart.map { now.timeIntervalSince($0) > 86_400 } ?? false)
        d.set(unknown ? Date.distantPast : now, forKey: key)
        return unknown ? nil : now
    }

    private var todayDiffBuilt = Date.distantPast
    private var digestBuilt = Date.distantPast
    private var useCosts: [AppUseCost] = []
    private var unplugPattern: UnplugPattern?

    // MARK: Accessories

    private var bluetoothDevices: [DeviceBattery] = []
    private var bluetoothRead = Date.distantPast

    /// `system_profiler` takes a second or two, so it runs off the main thread
    /// and only while someone is looking.
    private func readBluetoothDevices() {
        bluetoothRead = Date()
        Task.detached(priority: .utility) {
            let found = DeviceBatteries.readBluetooth()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.bluetoothDevices = found
                self.state.devices = DeviceBatteries.merge(hid: DeviceBatteries.readHID(), bluetooth: found)
            }
        }
    }

    // MARK: App detail and export

    /// One app's last week, for its detail page.
    public func appDetail(_ name: String) -> AppDetail? {
        guard let store = recorder?.store else { return nil }
        let now = Date()
        let since = Calendar.current.startOfDay(for: now).addingTimeInterval(-6 * 86_400)
        guard let hours = try? store.appHours(name, since: since) else { return nil }
        let all = ((try? store.topApps(since: since, limit: 500)) ?? []).reduce(0) { $0 + $1.joules }
        return AppDetail.build(name: name, hours: hours, context: (try? store.hourDetails(since: since)) ?? [],
                               allAppsJoules: all, now: now)
    }

    /// History as CSV text.
    public func exportCSV(_ kind: CSVKind) -> String? {
        guard let store = recorder?.store else { return nil }
        switch kind {
        case .minutes: return (try? store.samples(since: .distantPast)).map(CSVExport.samples)
        case .hours: return (try? store.hourDetails(since: .distantPast)).map(CSVExport.hours)
        case .apps:
            return (try? store.topApps(since: Date().addingTimeInterval(-30 * 86_400), limit: 500)).map(CSVExport.apps)
        }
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
    /// Exponential smoothing so the per-app list doesn't reshuffle every tick.
    private func smooth(_ rows: [DashboardState.AppRow]) -> [DashboardState.AppRow] {
        var next: [String: Double] = [:]
        let out = rows.map { r -> DashboardState.AppRow in
            var r = r
            if let prev = smoothedWatts[r.name] {
                let w = prev * 0.6 + r.watts * 0.4
                r.gpuWatts *= r.watts > 0 ? w / r.watts : 0
                r.watts = w
            }
            next[r.name] = r.watts
            return r
        }
        smoothedWatts = next
        return out.sorted { $0.watts > $1.watts }
    }

    static func rows(_ apps: [AppUsage]) -> [DashboardState.AppRow] {
        var merged: [String: DashboardState.AppRow] = [:]
        let me = getpid()
        // Leave Stamina out of the live list: while its own window is open it's mostly measuring itself.
        for a in apps where !a.pids.contains(me) {
            var r = merged[a.name] ?? .init(name: a.name, bundlePath: a.bundlePath, watts: 0)
            r.watts += a.watts ?? 0
            r.cpuPercent += a.cpuPercent
            r.gpuWatts += a.gpuWatts
            if r.bundlePath == nil { r.bundlePath = a.bundlePath }
            merged[a.name] = r
        }
        return merged.values
            .filter { $0.watts > 0.005 || $0.cpuPercent > 0.5 }
            .sorted { $0.watts > $1.watts }
            .prefix(25)
            .map { $0 }
    }
}
