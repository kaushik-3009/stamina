import BatteryCore
import Foundation

/// Keeps macOS's own Charge Limit in step with Stamina's, so limits of 80–95%
/// hold the battery on the charger instead of cycling (cut charger, drain,
/// charge again). Runs in the user's process: the app, Shortcuts and the CLI.
public enum AppleLimitSync {
    public enum Action: Equatable, Sendable { case hold(Int), release, leave }

    /// Call on a config the user just changed, before sending it to the helper.
    /// Snaps limits of 80–99% to a step macOS supports and marks it managed.
    public static func prepare(_ c: inout ChargeConfig) {
        if let step = AppleChargeLimit.step(for: c.limit) {
            c.limit = step
            c.nativeHold = step
        } else {
            c.nativeHold = nil
        }
    }

    /// What macOS's limit should be right now. Boosts, top-ups and calibration
    /// charge past the limit, so macOS's limit steps aside while they run.
    public static func desired(_ c: ChargeConfig, wasManaged: Bool, now: Date = Date()) -> Action {
        guard let hold = c.nativeHold else { return wasManaged ? .release : .leave }
        if c.calibration != nil { return .release }
        let target = ChargePolicy.effectiveLimit(c, .init(percent: 50, pluggedIn: true, adapterCut: false, now: now))
        return target <= hold ? .hold(hold) : .release
    }

    /// Applies `desired` to macOS. Cheap when nothing needs to change.
    @discardableResult
    public static func reconcile(_ c: ChargeConfig, wasManaged: Bool, now: Date = Date()) -> Bool {
        switch desired(c, wasManaged: wasManaged, now: now) {
        case .hold(let n):
            if AppleChargeLimit.read() == .init(enabled: true, limit: n) { return true }
            return AppleChargeLimit.hold(at: n)
        case .release:
            if AppleChargeLimit.read()?.enabled == false { return true }
            return AppleChargeLimit.release()
        case .leave:
            return true
        }
    }

    /// Before sending a changed config: re-snap when the limit changed.
    public static func willApply(_ new: inout ChargeConfig, old: ChargeConfig) {
        if new.limit != old.limit || (new.nativeHold == nil && AppleChargeLimit.step(for: new.limit) != nil) {
            prepare(&new)
        }
    }

    /// After the helper accepted it: bring macOS's limit in line.
    public static func didApply(_ new: ChargeConfig, old: ChargeConfig) {
        reconcile(new, wasManaged: old.nativeHold != nil || new.nativeHold != nil)
    }
}
