import BatteryCore
import Foundation
import Licensing
import Observation
import UserNotifications

/// Delivers the opt-in alerts from `AlertEngine`. All alerts start off; the
/// user turns them on in Settings → Notifications.
@MainActor
@Observable
public final class Notifier {
    public static let shared = Notifier()

    public private(set) var authorized: Bool?
    private var alertState: AlertState
    private let defaults: UserDefaults

    static let stateKey = "alerts.state"
    public static func key(_ k: AlertKind) -> String { "alerts.\(k.rawValue)" }
    public static let thresholdKey = "alerts.lowThreshold"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        alertState = defaults.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(AlertState.self, from: $0) } ?? AlertState()
        Task { await refreshAuthorization() }
    }

    public var enabled: Set<AlertKind> {
        Set(AlertKind.allCases.filter { defaults.bool(forKey: Self.key($0)) })
    }

    public var lowThreshold: Int {
        let v = defaults.integer(forKey: Self.thresholdKey)
        return v == 0 ? 20 : v
    }

    public func refreshAuthorization() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        authorized = switch s.authorizationStatus {
        case .authorized, .provisional: true
        case .denied: false
        default: nil
        }
    }

    /// Asks macOS for permission the first time an alert is switched on.
    public func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refreshAuthorization()
    }

    // MARK: Watched apps ("on battery, tell me when Docker is using power")

    public static let watchedAppsKey = "alerts.watchedApps"
    public static let watchWattsKey = "alerts.watchWatts"

    public var watchedApps: [String] {
        get { defaults.stringArray(forKey: Self.watchedAppsKey) ?? [] }
        set { defaults.set(newValue, forKey: Self.watchedAppsKey) }
    }

    public var watchWatts: Double {
        let v = defaults.double(forKey: Self.watchWattsKey)
        return v == 0 ? 0.5 : v
    }

    private var warnedThisSession: Set<String> = []

    func checkWatched(_ s: DashboardState) {
        guard authorized == true, s.battery != nil else { return }
        if s.isPluggedIn { warnedThisSession.removeAll(); return }
        let watched = Set(watchedApps)
        guard !watched.isEmpty else { return }
        for app in s.recentApps where watched.contains(app.name) && app.watts >= watchWatts && !warnedThisSession.contains(app.name) {
            warnedThisSession.insert(app.name)
            deliver(Alert(kind: .runawayApp, id: "watch-\(app.name)-\(Int(Date().timeIntervalSince1970))",
                          title: "\(app.name) is running on battery",
                          body: "It's using about \(Format.watts(app.watts)). Quit it if you don't need it right now."))
        }
    }

    // MARK: Weekly digest (Sunday evening, once a week, after a week of history)

    public static let digestKey = "alerts.weeklyDigest"
    static let digestSentKey = "alerts.weeklyDigest.lastWeek"

    /// On unless turned off (it only arrives if notifications are allowed).
    public var digestOn: Bool { defaults.object(forKey: Self.digestKey) as? Bool ?? true }

    /// Year and week number, so it goes out once per week.
    static func weekID(_ d: Date, _ cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return "\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
    }

    /// Sunday from 6 PM, or any later day of a week where it hasn't gone out.
    static func digestDue(now: Date, lastSent: String?, cal: Calendar = .current) -> Bool {
        let id = weekID(now, cal)
        guard id != lastSent else { return false }
        let c = cal.dateComponents([.weekday, .hour], from: now)
        return c.weekday == 1 && (c.hour ?? 0) >= 18
    }

    func checkDigest(_ s: DashboardState, now: Date = Date()) {
        // The first time a summary is ready, ask once for permission to send it.
        if digestOn, authorized == nil, s.weeklyDigest != nil, !defaults.bool(forKey: "alerts.weeklyDigest.asked") {
            defaults.set(true, forKey: "alerts.weeklyDigest.asked")
            Task { await requestPermission() }
            return
        }
        guard digestOn, authorized == true, let d = s.weeklyDigest,
              Self.digestDue(now: now, lastSent: defaults.string(forKey: Self.digestSentKey)) else { return }
        defaults.set(Self.weekID(now), forKey: Self.digestSentKey)
        deliver(Alert(kind: .limitReached, id: "digest-\(Self.weekID(now))", title: d.headline,
                      body: d.lines.prefix(4).joined(separator: "\n")))
    }

    public func sendDigestPreview(_ s: DashboardState) {
        guard let d = s.weeklyDigest else {
            deliver(Alert(kind: .limitReached, id: "digest-preview", title: "Your weekly summary",
                          body: "It starts after a week of use. You'll get it on Sunday evenings."))
            return
        }
        deliver(Alert(kind: .limitReached, id: "digest-preview", title: d.headline,
                      body: d.lines.prefix(4).joined(separator: "\n")))
    }

    func check(_ s: DashboardState, isPro: Bool) {
        checkWatched(s)
        checkDigest(s)
        var kinds = enabled
        guard !kinds.isEmpty, authorized == true, let b = s.battery else { return }
        if !isPro { kinds.remove(.runawayApp) }
        let runaway = s.insights.lazy.compactMap { i -> (String, String)? in
            if case .quitApp(let name)? = i.action { return (name, i.detail) }
            return nil
        }.first
        let input = AlertInput(percent: b.percent, pluggedIn: b.externalConnected || s.helper?.adapterCut == true,
                               limit: s.effectiveLimit, temperature: b.temperature, heatLimit: s.helper?.config.heatLimit,
                               runaway: runaway, minutesLeft: s.timeLeft?.minutes ?? b.timeToEmpty)
        let before = alertState
        let alerts = AlertEngine.evaluate(input, enabled: kinds, lowThreshold: lowThreshold, state: &alertState)
        if alertState != before, let data = try? JSONEncoder().encode(alertState) { defaults.set(data, forKey: Self.stateKey) }
        for a in alerts { deliver(a) }
    }

    public func sendTest() {
        deliver(Alert(kind: .limitReached, id: "test", title: "Stamina notifications are on",
                      body: "You'll hear from Stamina only for the alerts you switched on."))
    }

    private func deliver(_ a: Alert) {
        let c = UNMutableNotificationContent()
        c.title = a.title
        c.body = a.body
        if a.kind == .lowBattery || a.kind == .hotBattery { c.sound = .default }
        c.threadIdentifier = a.id.hasPrefix("digest") ? "digest" : a.kind.rawValue
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.id, content: c, trigger: nil))
    }
}
