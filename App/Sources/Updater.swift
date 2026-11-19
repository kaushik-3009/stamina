import Foundation
import Sparkle
import SwiftUI
import BatteryUI

/// Sparkle wrapper. Stays inert until a real EdDSA key is in Info.plist, so dev
/// builds never try to fetch or install anything.
@MainActor
@Observable
final class Updater {
    private let controller: SPUStandardUpdaterController?
    var canCheck = false
    private var observation: NSKeyValueObservation?

    static var configured: Bool {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.isEmpty
    }

    init() {
        guard Self.configured else { controller = nil; return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        observation = c.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] u, _ in
            let v = u.canCheckForUpdates
            Task { @MainActor in self?.canCheck = v }
        }
    }

    var controls: UpdateControls? {
        guard let controller else { return nil }
        return UpdateControls(
            canCheck: { [weak self] in self?.canCheck ?? false },
            check: { controller.checkForUpdates(nil) },
            automatic: Binding(get: { controller.updater.automaticallyChecksForUpdates },
                               set: { controller.updater.automaticallyChecksForUpdates = $0 }))
    }
}
