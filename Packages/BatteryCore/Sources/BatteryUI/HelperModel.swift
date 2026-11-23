import BatteryCore
import ChargeControl
import Foundation
import Observation

/// App-side state of the privileged helper: polls status while visible,
/// pushes config changes.
@MainActor
@Observable
public final class HelperModel {
    public private(set) var status: HelperStatus?
    public private(set) var error: String?
    public private(set) var busy = false

    private let client = HelperClient()
    private var adoptTried = false

    public init() {}

    public var installed: Bool { status != nil }

    public func refresh() async {
        do {
            status = try await client.status()
            error = nil
        } catch {
            status = nil
            self.error = "\(error)"
        }
    }

    /// Keeps macOS's Charge Limit in step (boosts and top-ups start and end on
    /// their own), and moves limits set by older versions onto it. Cheap.
    public func reconcileAppleLimit() async {
        guard let c = status?.config else { return }
        if c.nativeHold == nil, AppleChargeLimit.step(for: c.limit) != nil, !adoptTried {
            adoptTried = true       // once per launch (an older helper drops the field)
            await update { _ in }   // willApply adopts it
            return
        }
        // Derive the hold from the limit too, so an older helper that drops the
        // field doesn't switch the sync off.
        var managed = c
        if managed.nativeHold == nil { managed.nativeHold = AppleChargeLimit.step(for: c.limit) }
        AppleLimitSync.reconcile(managed, wasManaged: managed.nativeHold != nil)
    }

    public func update(_ change: (inout ChargeConfig) -> Void) async {
        guard let old = status?.config else { return }
        var c = old
        change(&c)
        AppleLimitSync.willApply(&c, old: old)
        // Show the change immediately; the helper's reply confirms (or reverts) it.
        status?.config = c.sanitized
        busy = true
        defer { busy = false }
        do {
            try await client.apply(c)
            AppleLimitSync.didApply(c, old: old)
            try? await Task.sleep(for: .milliseconds(250))
        } catch {
            self.error = "\(error)"
        }
        await refresh()
    }
}
