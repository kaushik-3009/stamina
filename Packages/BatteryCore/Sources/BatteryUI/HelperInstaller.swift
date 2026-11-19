import AppKit
import ChargeControl
import Foundation
import Observation
import ServiceManagement

/// Installs the privileged helper. Production: `SMAppService.daemon` with the
/// plist bundled at Contents/Library/LaunchDaemons (needs Developer ID signing
/// + notarization to be accepted). Dev: `make helper` installs it via launchd.
@MainActor
@Observable
public final class HelperInstaller {
    public enum State: Equatable {
        case notInstalled
        case needsApproval
        case installed(dev: Bool)
        case unavailable(String)
    }

    public private(set) var state: State = .notInstalled
    public private(set) var error: String?

    static let plistName = HelperConstants.machService + ".plist"
    static let devPlist = "/Library/LaunchDaemons/\(HelperConstants.machService).plist"

    private var service: SMAppService { SMAppService.daemon(plistName: Self.plistName) }

    public init() { refresh() }

    public var bundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appending(path: "Contents/Library/LaunchDaemons/\(Self.plistName)").path)
    }

    public func refresh() {
        if FileManager.default.fileExists(atPath: Self.devPlist) {
            state = .installed(dev: true)
            return
        }
        guard bundled else {
            state = .unavailable("This build doesn't include the helper. Run `make helper` in the project folder.")
            return
        }
        switch service.status {
        case .enabled: state = .installed(dev: false)
        case .requiresApproval: state = .needsApproval
        case .notRegistered, .notFound: state = .notInstalled
        @unknown default: state = .notInstalled
        }
    }

    public func install() {
        do {
            try service.register()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        refresh()
        if state == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    public func uninstall() async {
        do { try await service.unregister() } catch { self.error = error.localizedDescription }
        refresh()
    }

    public func openApproval() { SMAppService.openSystemSettingsLoginItems() }
}
