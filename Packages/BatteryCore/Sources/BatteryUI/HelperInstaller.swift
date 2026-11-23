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

    // MARK: Developer installs
    // `make helper` copies the helper out of the app, so app updates don't reach
    // it. (SMAppService runs it from inside the app, and the helper restarts
    // itself when an update replaces it.) Here the app compares the two copies
    // and, when they differ, copies its own over with one password prompt.

    static let devBinary = "/Library/PrivilegedHelperTools/\(HelperConstants.machService)"

    static var bundledBinary: String? {
        let p = Bundle.main.bundlePath + "/Contents/MacOS/batteryhelper"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    /// True when a developer install runs a different helper than this app carries.
    public var devHelperOutdated: Bool {
        guard state == .installed(dev: true), let b = Self.bundledBinary,
              let installed = FileManager.default.contents(atPath: Self.devBinary),
              let bundled = FileManager.default.contents(atPath: b) else { return false }
        return installed != bundled
    }

    /// Identifies the bundled helper build, so a declined prompt isn't repeated.
    public var bundledHelperID: String {
        guard let b = Self.bundledBinary,
              let a = try? FileManager.default.attributesOfItem(atPath: b) else { return "" }
        return "\((a[.size] as? Int) ?? 0)-\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// Copies the bundled helper into place and restarts it. Asks for an admin password.
    @discardableResult
    public func updateDevHelper() -> Bool {
        guard let b = Self.bundledBinary else { return false }
        let label = HelperConstants.machService
        let sh = "install -m 755 -o root -g wheel '\(b)' '\(Self.devBinary)' && launchctl kickstart -k system/\(label)"
        let script = "do shell script \"\(sh)\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) != -128 {
                error = (err[NSAppleScript.errorMessage] as? String) ?? "Couldn't update the helper."
            }
            return false
        }
        error = nil
        refresh()
        return true
    }
}
