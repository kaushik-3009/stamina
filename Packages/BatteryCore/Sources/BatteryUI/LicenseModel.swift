import Foundation
import Licensing
import Observation

@MainActor
@Observable
public final class LicenseModel {
    public private(set) var plan: Plan
    public var error: String?
    private let store: LicenseStore

    public static let buyURL = URL(string: "https://example.com/buy")!   // TODO(M6): real store page

    public init(store: LicenseStore = LicenseStore()) {
        self.store = store
        plan = store.plan()
    }

    public var isPro: Bool { plan.isPro }

    public func activate(_ key: String) {
        do {
            try store.activate(key)
            error = nil
        } catch {
            self.error = "\(error)"
        }
        plan = store.plan()
    }

    public func deactivate() {
        store.deactivate()
        plan = store.plan()
    }

    public func refresh() { plan = store.plan() }
}
