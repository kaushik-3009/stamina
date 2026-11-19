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

    func check(_ s: DashboardState, isPro: Bool) {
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
        c.threadIdentifier = a.kind.rawValue
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.id, content: c, trigger: nil))
    }
}
