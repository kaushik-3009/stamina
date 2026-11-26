import BatteryCore
import ChargeControl
import Foundation

/// Everything the menu bar and popover draw. A plain value so views are pure
/// functions of it — which is what lets `uipreview` render every state to PNG.
public struct DashboardState: Sendable, Equatable {
    public struct AppRow: Sendable, Equatable, Identifiable {
        public var id: String { name }
        public var name: String
        public var bundlePath: String?
        public var watts: Double
        public var cpuPercent: Double
        /// The GPU part of `watts`.
        public var gpuWatts: Double = 0
        /// Total energy over the range (24 h / 7 days lists).
        public var energyWh: Double?
        /// Hours the app was in front over the range, for cost per hour of use.
        public var hoursUsed: Double?

        public init(name: String, bundlePath: String? = nil, watts: Double, cpuPercent: Double = 0,
                    gpuWatts: Double = 0, energyWh: Double? = nil) {
            self.name = name; self.bundlePath = bundlePath; self.watts = watts; self.cpuPercent = cpuPercent
            self.gpuWatts = gpuWatts; self.energyWh = energyWh
        }
    }

    public struct HistoryPoint: Sendable, Equatable {
        public var time: Date
        public var percent: Int
        public var charging: Bool
        public var systemWatts: Double?
        public init(time: Date, percent: Int, charging: Bool, systemWatts: Double?) {
            self.time = time; self.percent = percent; self.charging = charging; self.systemWatts = systemWatts
        }
    }

    public var battery: BatterySnapshot?
    public var systemWatts: Double?
    public var adapterWatts: Double?
    public var chargeLimit: NativeChargeLimit?
    public var liveApps: [AppRow] = []
    public var dayApps: [AppRow] = []          // average watts over the last 24 h
    public var weekApps: [AppRow] = []         // average watts over the last 7 days
    public var keepingAwake: [PowerAssertion] = []
    public var system: SystemState?
    public var history: [HistoryPoint] = []
    public var error: String?
    /// Set by the app when the charge-control helper is reachable.
    public var helper: HelperStatus?
    public var insights: [Insight] = []
    public var breakdown: PowerBreakdown?
    public var timeLeft: TimeEstimate?
    public var timeToLimit: Int?
    public var advice: ChargingAdvice?
    public var healthForecast: HealthForecast?
    /// Daily health readings, chargers used, and when the charge limit went on.
    public var healthHistory: [HealthPoint] = []
    public var chargers: [ChargerRecord] = []
    public var limitSince: Date?
    /// Two-week patterns for the Battery Report window.
    public var report: BatteryReport?
    /// Today compared with the previous week.
    public var todayDiff: TodayDiff?
    /// Plain-language verdict on the charger and cable, when plugged in.
    public var chargerCheck: ChargerCheck?
    /// What the charge limit did over the last 30 days.
    public var limitSavings: LimitSavings?
    /// Days since Stamina started recording.
    public var historyDays: Double = 0
    /// The last seven days in one glance (after a week of history).
    public var weeklyDigest: WeeklyDigest?
    /// Mouse, keyboard, AirPods and other accessories with a battery.
    public var devices: [DeviceBattery] = []
    /// Average watts per app over the last 10 minutes (for app alerts).
    public var recentApps: [AppRow] = []
    /// Pro or trial unlocks insights and predictions.
    public var isPro = true
    public var planLabel: String?

    /// The limit in force: ours if set, else macOS's, else 100.
    public var effectiveLimit: Int {
        if let l = helper?.config.limit, l < 100 { return l }
        return chargeLimit?.limit ?? 100
    }

    public init(battery: BatterySnapshot? = nil, systemWatts: Double? = nil, adapterWatts: Double? = nil,
                chargeLimit: NativeChargeLimit? = nil, liveApps: [AppRow] = [], dayApps: [AppRow] = [],
                keepingAwake: [PowerAssertion] = [], system: SystemState? = nil,
                history: [HistoryPoint] = [], error: String? = nil, helper: HelperStatus? = nil,
                insights: [Insight] = [], breakdown: PowerBreakdown? = nil) {
        self.helper = helper; self.insights = insights; self.breakdown = breakdown
        self.battery = battery; self.systemWatts = systemWatts; self.adapterWatts = adapterWatts
        self.chargeLimit = chargeLimit; self.liveApps = liveApps; self.dayApps = dayApps
        self.keepingAwake = keepingAwake; self.system = system; self.history = history; self.error = error
    }

    // MARK: Derived text

    public enum PowerMode: Equatable { case charging, onBattery, holding, full, sailing }

    /// Charger attached. While the helper cuts the charger macOS reports it as
    /// disconnected, so trust the helper's own presence check then.
    public var isPluggedIn: Bool {
        if battery?.externalConnected == true { return true }
        return helper?.adapterCut == true && helper?.pluggedIn == true
    }

    public var mode: PowerMode {
        guard let b = battery else { return .onBattery }
        if helper?.adapterCut == true && isPluggedIn { return .sailing }
        if !b.externalConnected { return .onBattery }
        if b.isCharging { return .charging }
        if b.isFullyCharged || b.percent >= 100 { return .full }
        return .holding
    }

    /// Plugged in at the limit with the battery out of the loop: the Mac runs
    /// on the charger and the battery neither charges nor drains.
    public var heldOnCharger: Int? {
        guard mode == .holding, let b = battery else { return nil }
        let limit = helper.flatMap { $0.config.limit < 100 ? $0.config.limit : nil } ?? chargeLimit?.limit
        guard let limit, b.percent >= limit - 1 else { return nil }
        return limit
    }

    /// One-line status under the big percentage.
    public var statusLine: String {
        guard let b = battery else { return error ?? "Reading battery…" }
        let limit = helper.flatMap { $0.config.limit < 100 ? $0.config.limit : nil } ?? chargeLimit?.limit
        switch mode {
        case .sailing:
            return "Charger off for now · \(helper?.reason ?? "running on battery")"
        case .charging:
            let m = timeToLimit ?? b.timeToFull
            let eta = m.map { " · \(Format.minutes($0)) to \(limit ?? 100)%" } ?? ""
            return "Charging\(eta)"
        case .onBattery:
            if let m = timeLeft?.minutes ?? b.timeToEmpty { return "On battery · \(Format.minutes(m)) left" }
            return "On battery · estimating…"
        case .holding:
            if let lim = heldOnCharger { return "Plugged in · battery resting at \(lim)%" }
            return "Plugged in · not charging"
        case .full:
            return "Plugged in · fully charged"
        }
    }
}

/// What to export as CSV.
public enum CSVKind: String, CaseIterable, Identifiable, Sendable {
    case minutes, hours, apps
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .minutes: "Minute by minute (last 2 days)"
        case .hours: "Hour by hour (all history)"
        case .apps: "Energy by app (last 30 days)"
        }
    }
    public var fileName: String {
        switch self {
        case .minutes: "stamina-minutes.csv"
        case .hours: "stamina-hours.csv"
        case .apps: "stamina-apps.csv"
        }
    }
}
