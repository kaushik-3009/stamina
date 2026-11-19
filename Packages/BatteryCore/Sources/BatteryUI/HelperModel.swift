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

    public func update(_ change: (inout ChargeConfig) -> Void) async {
        guard var c = status?.config else { return }
        change(&c)
        // Show the change immediately; the helper's reply confirms (or reverts) it.
        status?.config = c.sanitized
        busy = true
        defer { busy = false }
        do {
            try await client.apply(c)
            try? await Task.sleep(for: .milliseconds(250))
        } catch {
            self.error = "\(error)"
        }
        await refresh()
    }
}
