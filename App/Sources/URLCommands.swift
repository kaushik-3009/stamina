import AppKit
import BatteryUI
import ChargeControl
import Foundation

/// `stamina://` links, used by the Control Center controls (which run in the
/// sandboxed widget extension and can't reach the charge helper themselves).
///
///   stamina://limit/on | off | toggle   charge limit (remembers your last limit)
///   stamina://full                      charge to 100% once (24 h), again to cancel
///   stamina://open                      open the Stamina window
enum URLCommands {
    static let received = Notification.Name("app.getstamina.url")
    static let lastLimitKey = "lastChargeLimit"

    /// Runs a command; returns true when the window should open.
    @MainActor
    static func run(_ url: URL, helper: HelperModel) async -> Bool {
        guard url.scheme == "stamina" else { return false }
        switch url.host() {
        case "limit":
            await helper.refresh()
            let current = helper.status?.config.limit ?? 100
            let arg = url.pathComponents.dropFirst().first ?? "toggle"
            let turnOn = arg == "on" || (arg == "toggle" && current >= 100)
            await helper.update { c in
                if turnOn {
                    let saved = UserDefaults.standard.integer(forKey: lastLimitKey)
                    c.limit = saved > 0 && saved < 100 ? saved : 80
                } else {
                    if c.limit < 100 { UserDefaults.standard.set(c.limit, forKey: lastLimitKey) }
                    c.limit = 100
                }
            }
        case "full":
            await helper.refresh()
            let active = (helper.status?.config.boost?.until ?? .distantPast) > Date()
            await helper.update { c in
                c.boost = active ? nil : .init(target: 100, until: Date().addingTimeInterval(24 * 3600))
            }
        case "open":
            return true
        default:
            break
        }
        return false
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { NotificationCenter.default.post(name: URLCommands.received, object: url) }
    }
}
