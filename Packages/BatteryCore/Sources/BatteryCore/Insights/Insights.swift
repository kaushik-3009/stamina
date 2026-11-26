import Foundation

/// One finding to show the user, most important first.
public struct Insight: Sendable, Equatable, Identifiable {
    public enum Severity: Int, Sendable, Comparable {
        case info = 0, tip = 1, warning = 2
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: String
    public var severity: Severity
    public var icon: String          // SF Symbol
    public var title: String
    public var detail: String
    /// Something the user can do about it right from the insight.
    public var action: Action?

    public enum Action: Sendable, Equatable {
        case quitApp(String)
        /// Turn the keyboard backlight off.
        case keyboardLightOff
        /// Charge to `target`% until `until`, then go back to the usual limit.
        case topUp(target: Int, until: Date)
        /// Set a weekly top-up schedule ready by this time.
        case scheduleTopUp(weekdays: Set<Int>, hour: Int, minute: Int)
    }

    public init(id: String, severity: Severity, icon: String, title: String, detail: String, action: Action? = nil) {
        self.id = id; self.severity = severity; self.icon = icon; self.title = title; self.detail = detail
        self.action = action
    }

    /// Insights about the same thing share a topic; only the first is shown.
    var topic: String {
        for p in ["runaway-", "spike-", "background"] where id.hasPrefix(p) {
            return "app:" + id.dropFirst(p.count)
        }
        if id.hasPrefix("drain-") || id.hasPrefix("mac-") { return "pace" }
        return id
    }
}

/// Where the power is going right now (watts).
public struct PowerBreakdown: Sendable, Equatable {
    public var total: Double
    public var display: Double       // estimated from brightness
    public var apps: Double          // measured per-process energy (CPU, plus GPU work they drive)
    public var system: Double        // the rest: memory, SSD, radios, idle SoC, other displays

    public init(total: Double, display: Double, apps: Double, system: Double) {
        self.total = total; self.display = display; self.apps = apps; self.system = system
    }
}

/// Everything the rules look at. Built by the app from live readings + history.
public struct InsightInput: Sendable {
    public struct App: Sendable, Equatable {
        public var name: String
        public var watts: Double
        public init(name: String, watts: Double) { self.name = name; self.watts = watts }
    }

    public var battery: BatterySnapshot?
    public var systemWatts: Double?
    public var gpuWatts: Double?
    public var brightness: Double?           // 0–1, built-in display
    public var lidClosed: Bool = false
    public var lowPowerMode: Bool = false
    public var adapterCutByHelper: Bool = false
    /// Apps' average watts over the last ~10 min (from history).
    public var recentApps: [App] = []
    /// Apps keeping the display/system awake (already filtered to real apps).
    public var keepingAwake: [PowerAssertion] = []
    /// Per-app energy today vs the average day of the previous week (joules).
    public var todayApps: [AppTotal] = []
    public var baselineAppsPerDay: [AppTotal] = []
    public var todayDrain: DischargeStats?
    public var baselineDrain: DischargeStats?
    public var lastSleep: SleepSession?
    /// Two-week patterns (charging habits, heavy hours, screen share).
    public var report: BatteryReport?
    /// The charge limit in force (100 = none).
    public var limit = 100
    /// Keyboard backlight, when the Mac has one.
    public var keyboard: KeyboardBacklight.State?
    /// Upcoming calendar events (only when the user turned Calendar advice on).
    public var events: [CalendarEvent] = []
    /// Real apps drawing power with no windows open (background).
    public var backgroundApps: [App] = []
    /// Days since Stamina started recording. Comparisons with "usual" wait for a full week.
    public var historyDays: Double = 0
    /// Usable battery energy when full (Wh), to put energy in % of a charge.
    public var fullWh: Double?
    /// Mouse, keyboard, trackpad, headphones.
    public var devices: [DeviceBattery] = []
    /// Charger verdict, when plugged in.
    public var chargerVerdict: ChargerCheck.Verdict?
    /// What the whole Mac draws per awake hour, on the charger or battery:
    /// today and on a usual day of the past week (W).
    /// When the Mac usually comes off the charger, and whether a top-up is already scheduled.
    public var unplugPattern: UnplugPattern?
    public var topUpScheduled = false
    /// Cost per hour in front, for apps used this week.
    public var useCosts: [AppUseCost] = []
    public var todayMacWatts: Double?
    public var usualMacWatts: Double?
    public var now = Date()

    public init() {}
}

public enum InsightEngine {
    // MARK: Power model

    /// Built-in display power vs brightness for a ~13–15" Apple Silicon laptop
    /// panel: ~0.6 W at minimum, ~5 W at full. An estimate; refined per model later.
    public static func displayWatts(brightness: Double?, lidClosed: Bool) -> Double {
        guard let b = brightness, !lidClosed, b > 0 else { return 0 }
        return 0.6 + displaySlope * b * b
    }

    public static let defaultDisplaySlope = 4.4
    /// Watts from minimum to full brightness; measured per Mac when the user runs the screen check.
    nonisolated(unsafe) public static var displaySlope = defaultDisplaySlope

    public static func breakdown(_ i: InsightInput, liveAppWatts: Double) -> PowerBreakdown? {
        guard let total = i.systemWatts, total > 0 else { return nil }
        let display = min(displayWatts(brightness: i.brightness, lidClosed: i.lidClosed), total)
        let apps = min(liveAppWatts, max(0, total - display))
        return PowerBreakdown(total: total, display: display, apps: apps, system: max(0, total - display - apps))
    }

    /// Energy left in the battery (Wh).
    static func remainingWh(_ b: BatterySnapshot) -> Double? {
        guard let mAh = b.remainingCapacity, b.voltage > 0 else { return nil }
        return Double(mAh) * Double(b.voltage) / 1_000_000
    }

    /// Extra battery time from saving `watts`, at the current total draw.
    static func minutesGained(saving watts: Double, total: Double, battery: BatterySnapshot?) -> Int? {
        guard let b = battery, let wh = remainingWh(b), total > watts + 0.5 else { return nil }
        let before = wh / total, after = wh / (total - watts)
        return Int(((after - before) * 60).rounded())
    }

    // MARK: Rules

    public static func insights(_ i: InsightInput) -> [Insight] {
        let rules: [(InsightInput) -> Insight?] = [
            runawayApp, systemTask, drainVsUsual, macVsUsual, weakCharger, chargerAdvice, hotBattery, overnightDrain,
            brightnessTip, displayAwake, lowPowerTip, appSpike, busyGPU,
            backgroundApps, highChargeHabit, deepDischargeHabit, screenShare, heavyHours,
            keyboardLight, accessoryLow, weekVsLastWeek, costliestToUse, learnedTopUp, CalendarAdvisor.insight,
        ]
        // One per topic: the first rule to speak wins (e.g. runaway beats spike for the same app).
        var seen = Set<String>()
        return rules.compactMap { $0(i) }
            .filter { seen.insert($0.topic).inserted }
            .sorted { $0.severity > $1.severity }
    }

    /// A full week of history before saying anything is "usual".
    public static let weekOfHistory = 7.0

    static func hasWeek(_ i: InsightInput) -> Bool { i.historyDays >= weekOfHistory }

    /// Share of a full charge, for joules of energy.
    static func batteryShare(_ joules: Double, _ i: InsightInput) -> Double? {
        guard let wh = i.fullWh, wh > 1 else { return nil }
        return joules / 3600 / wh
    }

    static func onBattery(_ i: InsightInput) -> Bool {
        (i.battery.map { !$0.externalConnected } ?? false) || i.adapterCutByHelper
    }

    static func runawayApp(_ i: InsightInput) -> Insight? {
        guard let top = i.recentApps.filter({ SystemTasks.lookup($0.name) == nil }).max(by: { $0.watts < $1.watts }),
              top.watts >= 2.5 else { return nil }
        let share = i.systemWatts.map { ", \(Int((top.watts / max($0, top.watts)) * 100))% of your Mac's power" } ?? ""
        var detail = "Averaging \(fmtW(top.watts)) over the last 10 minutes\(share)."
        if onBattery(i), let total = i.systemWatts,
           let m = minutesGained(saving: top.watts, total: total, battery: i.battery), m >= 10 {
            detail += " Quitting it would add about \(fmtMin(m))."
        }
        return Insight(id: "runaway-\(top.name)", severity: .warning, icon: "flame",
                       title: "\(top.name) is using a lot of power", detail: detail, action: .quitApp(top.name))
    }

    static func drainVsUsual(_ i: InsightInput) -> Insight? {
        guard hasWeek(i), let today = i.todayDrain, let base = i.baselineDrain, base.watts > 0.5, today.minutes >= 30 else { return nil }
        let ratio = today.watts / base.watts
        if ratio >= 1.3 {
            var detail = "On battery today your Mac averages \(fmtW(today.watts)) vs \(fmtW(base.watts)) usually."
            if let culprit = biggestIncrease(i) { detail += " Biggest change: \(culprit)." }
            return Insight(id: "drain-high", severity: .warning, icon: "chart.line.uptrend.xyaxis",
                           title: "Draining \(Int(((ratio - 1) * 100).rounded()))% faster than usual", detail: detail)
        }
        if ratio <= 0.8 {
            return Insight(id: "drain-low", severity: .info, icon: "leaf",
                           title: "Lighter day than usual",
                           detail: "\(fmtW(today.watts)) on battery today vs \(fmtW(base.watts)) on a typical day.")
        }
        return nil
    }

    /// The Mac's own power today vs usual, whatever it runs on. Most Macs live
    /// on the charger, where battery drain says nothing.
    static func macVsUsual(_ i: InsightInput) -> Insight? {
        guard hasWeek(i), let t = i.todayMacWatts, let u = i.usualMacWatts, u > 1 else { return nil }
        let ratio = t / u
        if ratio >= 1.35, t - u >= 1.5 {
            var detail = "Averaging \(fmtW(t)) while awake today vs \(fmtW(u)) on a usual day, plugged in or not."
            if let culprit = biggestIncrease(i) { detail += " Biggest change: \(culprit)." }
            return Insight(id: "mac-high", severity: .info, icon: "chart.line.uptrend.xyaxis",
                           title: "Your Mac is working \(Int(((ratio - 1) * 100).rounded()))% harder than usual", detail: detail)
        }
        if ratio <= 0.75, u - t >= 1.5 {
            return Insight(id: "mac-low", severity: .info, icon: "leaf", title: "A lighter day than usual",
                           detail: "Your Mac averages \(fmtW(t)) today vs \(fmtW(u)) usually.")
        }
        return nil
    }

    /// With a limit on, offer a top-up ready for when the Mac usually leaves the charger.
    static func learnedTopUp(_ i: InsightInput) -> Insight? {
        guard let p = i.unplugPattern, !i.topUpScheduled, i.limit < 95 else { return nil }
        return Insight(id: "learned-topup", severity: .tip, icon: "calendar.badge.clock",
                       title: "You usually unplug around \(p.summary)",
                       detail: "Stamina can charge to 100% just before then and keep the \(i.limit)% limit the rest of the time, so you leave with a full battery.",
                       action: .scheduleTopUp(weekdays: p.weekdays, hour: p.readyHour, minute: p.readyMinute))
    }

    /// The app that costs the most per hour of use, when it stands well apart.
    static func costliestToUse(_ i: InsightInput) -> Insight? {
        let used = i.useCosts.filter { $0.hoursUsed >= 2 }
        guard used.count >= 3, let top = used.first, top.wattsPerHour >= 3 else { return nil }
        let rest = used.dropFirst().map(\.wattsPerHour).sorted()
        let median = rest[rest.count / 2]
        guard top.wattsPerHour >= median * 2 else { return nil }
        let name = SystemTasks.displayName(top.app)
        let cost = batteryShare(top.wattsPerHour * 3600, i).map { "about \(pct($0)) of your battery" } ?? fmtW(top.wattsPerHour)
        let times = top.wattsPerHour / max(median, 0.1)
        return Insight(id: "use-cost", severity: .info, icon: "hourglass",
                       title: "An hour of \(name) costs \(cost)",
                       detail: "That's \(String(format: "%.0f", times))× a typical app you use. Measured over \(Int(top.hoursUsed.rounded())) h in front this week, background work included. Worth plugging in for long sessions.")
    }

    /// App whose energy today grew most over its daily average.
    static func biggestIncrease(_ i: InsightInput) -> String? {
        let base = Dictionary(i.baselineAppsPerDay.map { ($0.app, $0.joules) }, uniquingKeysWith: +)
        let deltas = i.todayApps.map { ($0.app, $0.joules - (base[$0.app] ?? 0)) }
        guard let (app, dj) = deltas.max(by: { $0.1 < $1.1 }), dj > 300 else { return nil }
        let name = SystemTasks.displayName(app)
        if let extra = batteryShare(dj, i), extra >= 0.02 {
            return "\(name), about \(Int((extra * 100).rounded()))% of a charge more than usual"
        }
        return (base[app] ?? 0) > 50 ? name : "\(name), new today"
    }

    /// An app or background task that took a real slice of the battery today,
    /// well above its usual day. Said in % of a charge, which means something;
    /// "6× its usual energy" of a tiny number doesn't.
    static func appSpike(_ i: InsightInput) -> Insight? {
        guard hasWeek(i), drainVsUsual(i)?.id != "drain-high" else { return nil }
        let base = Dictionary(i.baselineAppsPerDay.map { ($0.app, $0.joules) }, uniquingKeysWith: +)
        let spikes = i.todayApps.compactMap { t -> (String, Double, Double)? in
            let b = base[t.app] ?? 0
            guard let now = batteryShare(t.joules, i), now >= 0.05,
                  let usual = batteryShare(b, i), t.joules >= max(b * 2, b + 0.04 * (i.fullWh ?? 0) * 3600) else { return nil }
            return (t.app, now, usual)
        }
        guard let (app, now, usual) = spikes.max(by: { $0.1 - $0.2 < $1.1 - $1.2 }) else { return nil }
        let task = SystemTasks.lookup(app)
        let usualText = usual < 0.01 ? "It barely runs on a usual day." : "Usually about \(pct(usual))."
        return Insight(id: "spike-\(app)", severity: .info, icon: task == nil ? "arrow.up.forward.app" : "gearshape.2",
                       title: "\(task?.name ?? app) used \(pct(now)) of a full charge today",
                       detail: usualText + (task.map { " " + $0.why } ?? ""))
    }

    /// A known macOS background task working hard right now.
    static func systemTask(_ i: InsightInput) -> Insight? {
        let busy = i.recentApps.compactMap { a in SystemTasks.lookup(a.name).map { ($0, a.watts) } }
        let grouped = Dictionary(busy.map { ($0.0.name, ($0.0, $0.1)) }, uniquingKeysWith: { ($0.0, $0.1 + $1.1) })
        guard let (task, w) = grouped.values.max(by: { $0.1 < $1.1 }), w >= 1.5,
              task.name != "Screen drawing (WindowServer)" || w >= 4 else { return nil }
        var detail = "Using \(fmtW(w)) right now. " + task.why
        if onBattery(i), let total = i.systemWatts, let m = minutesGained(saving: w, total: total, battery: i.battery), m >= 15 {
            detail += " On its own it costs about \(fmtMin(m)) of battery."
        }
        return Insight(id: "task-\(task.name)", severity: onBattery(i) ? .tip : .info, icon: "gearshape.2",
                       title: "\(task.name) is busy", detail: detail)
    }

    /// An accessory that will run out soon.
    static func accessoryLow(_ i: InsightInput) -> Insight? {
        guard let d = i.devices.filter({ !$0.charging && $0.percent <= 15 }).min(by: { $0.percent < $1.percent }) else { return nil }
        return Insight(id: "device-\(d.name)", severity: d.percent <= 5 ? .warning : .tip, icon: d.symbol,
                       title: "\(d.name) is at \(d.percent)%",
                       detail: d.percent <= 5 ? "It will switch off soon. Charge it now." : "Charge it tonight so it lasts tomorrow.")
    }

    /// Advice from the charger check, when the simple weak-charger rule didn't fire.
    static func chargerAdvice(_ i: InsightInput) -> Insight? {
        guard let v = i.chargerVerdict, weakCharger(i) == nil else { return nil }
        switch v {
        case .phoneCharger:
            return Insight(id: "charger-phone", severity: .tip, icon: "powerplug",
                           title: "This looks like a phone charger",
                           detail: "It can keep the Mac going while idle, but charges slowly and may fall behind under load.")
        case .cableLimit:
            return Insight(id: "charger-cable", severity: .tip, icon: "cable.connector",
                           title: "The cable is limiting your charger",
                           detail: "The charger can give more than this cable carries. A 100 W or 240 W USB-C cable charges faster.")
        default:
            return nil
        }
    }

    /// The week so far vs the week before, after two weeks of history.
    static func weekVsLastWeek(_ i: InsightInput) -> Insight? {
        guard i.historyDays >= 14, let r = i.report, r.dailyBatteryWh.count >= 10 else { return nil }
        let days = r.dailyBatteryWh.sorted { $0.day < $1.day }
        let last7 = days.suffix(7).map(\.wh), prev7 = days.dropLast(7).suffix(7).map(\.wh)
        guard prev7.count >= 5 else { return nil }
        let a = last7.reduce(0, +) / Double(last7.count), b = prev7.reduce(0, +) / Double(prev7.count)
        guard b > 2 else { return nil }
        let change = a / b - 1
        guard abs(change) >= 0.2 else { return nil }
        let more = change > 0
        let top = r.topApps.first.map { " \(SystemTasks.displayName($0.name)) is still your biggest app." } ?? ""
        return Insight(id: "week-trend", severity: .info, icon: more ? "chart.line.uptrend.xyaxis" : "leaf",
                       title: more ? "Used \(Int((change * 100).rounded()))% more battery this week"
                                   : "Used \(Int((-change * 100).rounded()))% less battery this week",
                       detail: "About \(String(format: "%.0f", a)) Wh a day vs \(String(format: "%.0f", b)) Wh the week before.\(top)")
    }

    static func pct(_ share: Double) -> String { "\(max(1, Int((share * 100).rounded())))%" }

    static func weakCharger(_ i: InsightInput) -> Insight? {
        guard let b = i.battery, b.externalConnected, !i.adapterCutByHelper else { return nil }
        let rated = b.adapter?.watts
        if b.batteryWatts < -1, let total = i.systemWatts {
            return Insight(id: "charger-weak", severity: .warning, icon: "powerplug",
                           title: "Charger can't keep up",
                           detail: "Your Mac uses \(fmtW(total)) but \(rated.map { "the \($0) W charger" } ?? "the charger") isn't covering it, so the battery is draining while plugged in.")
        }
        if let r = rated, r < 30, b.isCharging {
            return Insight(id: "charger-slow", severity: .tip, icon: "tortoise",
                           title: "Slow charger (\(r) W)",
                           detail: "A 30 W or stronger USB-C PD charger would charge noticeably faster.")
        }
        return nil
    }

    static func hotBattery(_ i: InsightInput) -> Insight? {
        guard let t = i.battery?.temperature else { return nil }
        if t >= 45 {
            return Insight(id: "hot", severity: .warning, icon: "thermometer.sun",
                           title: "Battery is hot (\(Int(t)) °C)",
                           detail: "Heat ages batteries fastest. Unplug heavy work, give it airflow, or set a lower charge limit.")
        }
        if t >= 40, i.battery?.isCharging == true {
            return Insight(id: "warm-charging", severity: .tip, icon: "thermometer.medium",
                           title: "Charging while warm (\(Int(t)) °C)",
                           detail: "Charging when warm adds wear. A charge limit keeps it out of the stressful top range.")
        }
        return nil
    }

    static func overnightDrain(_ i: InsightInput) -> Insight? {
        guard let s = i.lastSleep, !s.pluggedIn, s.hours >= 2,
              i.now.timeIntervalSince(s.end) < 3 * 3600 else { return nil }
        let lost = s.percentStart - s.percentEnd
        let rate = s.percentPerHour
        if rate > 1 {
            var detail = "\(String(format: "%.1f", rate))%/h over \(String(format: "%.1f", s.hours)) h. Healthy sleep drain is under 1%/h."
            if s.darkWakes >= 3, let cause = s.wakeCause {
                detail += " It woke \(s.darkWakes) times in the background, mostly for \(cause)."
                if let by = s.wakeScheduler { detail += " Most were scheduled by \(by)." }
                detail += " " + sleepAdvice(cause, scheduler: s.wakeScheduler)
            } else {
                detail += " Bluetooth devices, network wakes or apps holding assertions are usual causes."
                    + (s.wakeReason.map { " Last wake: \($0)." } ?? "")
            }
            return Insight(id: "sleep-drain", severity: .warning, icon: "moon.zzz",
                           title: "Lost \(lost)% while asleep", detail: detail)
        }
        var detail = "Sleep drain was \(String(format: "%.1f", rate))%/h."
        if s.darkWakes >= 3, let cause = s.wakeCause {
            detail += " It woke \(s.darkWakes) times in the background, mostly for \(cause)."
            if let by = s.wakeScheduler { detail += " Most were scheduled by \(by)." }
        }
        return Insight(id: "sleep-ok", severity: .info, icon: "moon",
                       title: "Slept well: \(lost)% in \(String(format: "%.0f", s.hours)) h", detail: detail)
    }

    /// What to try for the usual cause of background wakes.
    static func sleepAdvice(_ cause: String, scheduler: String? = nil) -> String {
        if scheduler == "Apple Intelligence updates" {
            return "This usually settles once macOS finishes downloading its models. Leaving the Mac plugged in overnight lets it finish sooner."
        }
        if scheduler == "Time Machine" { return "Time Machine backs up during sleep when the backup disk is reachable. Plugging in overnight keeps it off the battery." }
        switch cause {
        case "Bluetooth or Wi-Fi":
            return "Turning Bluetooth off before closing the lid, or unpairing devices you no longer use, usually helps."
        case "network activity":
            return "Turning off Wake for network access in Battery settings stops most of these."
        case "scheduled system tasks":
            return "These are macOS chores like backups and updates. Leaving the Mac plugged in overnight lets them finish."
        default:
            return "Unplugging accessories before sleep can help."
        }
    }

    static func keyboardLight(_ i: InsightInput) -> Insight? {
        guard onBattery(i), !i.lidClosed, let k = i.keyboard, !k.suppressed, k.brightness >= 0.35 else { return nil }
        var detail = "It uses about \(fmtW(k.watts))."
        if let total = i.systemWatts, let m = minutesGained(saving: k.watts, total: total, battery: i.battery), m >= 5 {
            detail += " Turning it off adds about \(fmtMin(m))."
        }
        return Insight(id: "keyboard-light", severity: .tip, icon: "light.max",
                       title: "Keyboard light is at \(Int((k.brightness * 100).rounded()))%", detail: detail,
                       action: .keyboardLightOff)
    }

    static func brightnessTip(_ i: InsightInput) -> Insight? {
        guard onBattery(i), let b = i.brightness, b >= 0.75, !i.lidClosed, let total = i.systemWatts else { return nil }
        let saving = displayWatts(brightness: b, lidClosed: false) - displayWatts(brightness: 0.5, lidClosed: false)
        guard saving >= 1 else { return nil }
        let gain = minutesGained(saving: saving, total: total, battery: i.battery).map { " ≈ \(fmtMin($0)) more battery" } ?? ""
        return Insight(id: "brightness", severity: .tip, icon: "sun.max",
                       title: "Brightness is at \(Int(b * 100))%",
                       detail: "Dropping to 50% saves about \(fmtW(saving))\(gain).")
    }

    static func displayAwake(_ i: InsightInput) -> Insight? {
        guard onBattery(i), let a = i.keepingAwake.first(where: \.keepsDisplayOn) else { return nil }
        return Insight(id: "awake-\(a.processName)", severity: .tip, icon: "display",
                       title: "\(a.processName) is keeping your screen on",
                       detail: "\"\(a.name)\" stops the display from sleeping when you step away.")
    }

    static func lowPowerTip(_ i: InsightInput) -> Insight? {
        guard onBattery(i), let p = i.battery?.percent, p <= 25, !i.lowPowerMode else { return nil }
        return Insight(id: "lpm", severity: .tip, icon: "battery.25percent",
                       title: "Turn on Low Power Mode",
                       detail: "At \(p)%, Low Power Mode (Control Centre → Battery) can stretch what's left noticeably.")
    }

    static func busyGPU(_ i: InsightInput) -> Insight? {
        guard let g = i.gpuWatts, g >= 2.5 else { return nil }
        return Insight(id: "gpu", severity: .info, icon: "cpu",
                       title: "GPU is busy (\(fmtW(g)))",
                       detail: "Video, games, external displays or heavy web pages keep the GPU working.")
    }

    // MARK: Formatting

    // MARK: Patterns (two-week history)

    static func backgroundApps(_ i: InsightInput) -> Insight? {
        let bar = onBattery(i) ? 0.4 : 1.0
        let apps = i.backgroundApps.filter { $0.watts >= bar }.sorted { $0.watts > $1.watts }.prefix(3)
        guard let first = apps.first else { return nil }
        let total = apps.reduce(0) { $0 + $1.watts }
        let names = apps.count == 1 ? first.name : apps.dropLast().map(\.name).joined(separator: ", ") + " and " + apps.last!.name
        var detail = "\(fmtW(total)) with no windows open."
        if onBattery(i), let total = i.systemWatts,
           let m = minutesGained(saving: apps.reduce(0) { $0 + $1.watts }, total: total, battery: i.battery), m >= 10 {
            detail += " Quitting \(apps.count == 1 ? "it" : "them") would add about \(fmtMin(m))."
        }
        return Insight(id: "background", severity: onBattery(i) ? .tip : .info, icon: "macwindow.on.rectangle",
                       title: "\(names) \(apps.count == 1 ? "is" : "are") running in the background", detail: detail,
                       action: apps.count == 1 ? .quitApp(first.name) : nil)
    }

    static func highChargeHabit(_ i: InsightInput) -> Insight? {
        guard let r = i.report, r.days >= 3, i.limit >= 95, r.highChargeHoursPerWeek >= 20 else { return nil }
        return Insight(id: "habit-full", severity: .tip, icon: "battery.100percent",
                       title: "Your Mac sits at full charge \(Int(r.highChargeHoursPerWeek.rounded())) h a week",
                       detail: "Batteries wear fastest when kept full and plugged in. An 80% limit avoids most of that, and you can still top up before trips.")
    }

    static func deepDischargeHabit(_ i: InsightInput) -> Insight? {
        guard let r = i.report, r.days >= 5, r.deepDischargeDays >= 3 else { return nil }
        return Insight(id: "habit-deep", severity: .tip, icon: "battery.0percent",
                       title: "Went below 20% on \(r.deepDischargeDays) of the last \(min(14, Int(r.days.rounded()))) days",
                       detail: "Deep discharges add wear. Plugging in around 30% is gentler. A low-battery alert in Settings can remind you.")
    }

    static func screenShare(_ i: InsightInput) -> Insight? {
        guard let r = i.report, let share = r.displayShare, let b = r.avgBrightnessOnBattery,
              share >= 0.35, b >= 0.65 else { return nil }
        return Insight(id: "habit-screen", severity: .tip, icon: "sun.max",
                       title: "The screen uses about \(Int((share * 100).rounded()))% of your battery",
                       detail: "You average \(Int((b * 100).rounded()))% brightness on battery. Each 10% lower saves roughly 0.4 W.")
    }

    static func heavyHours(_ i: InsightInput) -> Insight? {
        guard let r = i.report, r.days >= 5, let avg = r.avgDrainWatts, let h = r.heaviestSlot,
              h.watts >= avg * 1.5, h.watts >= 6 else { return nil }
        let top = r.topApps.first.map { ". \($0.name) is your biggest app overall" } ?? ""
        return Insight(id: "habit-heavy", severity: .info, icon: "calendar",
                       title: "\(h.label) drains fastest",
                       detail: "About \(fmtW(h.watts)) vs \(fmtW(avg)) on average\(top). Plug in or plan around it.")
    }

    static func fmtW(_ w: Double) -> String { String(format: w < 10 ? "%.1f W" : "%.0f W", w) }
    static func fmtMin(_ m: Int) -> String { m < 60 ? "\(m) min" : String(format: "%.1f h", Double(m) / 60) }
}
