import AppKit
import BatteryCore
import ServiceManagement
import SwiftUI

public enum SettingsKeys {
    public static let menuBarStyle = "menuBarStyle"
    public static let onboardingDone = "onboardingDone"
}

public enum WindowIDs {
    public static let onboarding = "onboarding"
    public static let report = "report"
    public static let dashboard = "dashboard"
}

public struct SettingsView: View {
    let chargeLimit: NativeChargeLimit?
    let helper: HelperModel
    let license: LicenseModel
    let updates: UpdateControls?
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var confirmRemove = false
    @State private var removing = false

    public init(chargeLimit: NativeChargeLimit?, helper: HelperModel, license: LicenseModel,
                updates: UpdateControls? = nil) {
        self.chargeLimit = chargeLimit
        self.helper = helper
        self.license = license
        self.updates = updates
    }

    public var body: some View {
        TabView {
            Form {
                Picker("Menu bar shows", selection: $style) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { setLogin($0) }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Button("Run setup again…") { openWindow(id: WindowIDs.onboarding) }
                CLIInstallRow()
                HelperUpdateRow()
                Section {
                    Button("Remove charge helper…", role: .destructive) { confirmRemove = true }
                        .disabled(removing)
                } footer: {
                    Text("Charging goes back to normal right away. Remove the helper before deleting Stamina.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .confirmationDialog("Remove the charge helper?", isPresented: $confirmRemove) {
                Button("Remove", role: .destructive) {
                    removing = true
                    Task {
                        // Hand charging back to macOS before the helper goes away.
                        await helper.update { $0 = .default }
                        await HelperInstaller().uninstall()
                        await helper.refresh()
                        removing = false
                    }
                }
            } message: {
                Text("Charge limits and the other charging features stop working until you run setup again.")
            }
            .tabItem { Label("General", systemImage: "gearshape") }

            ChargingSettingsView(helper: helper, nativeLimit: chargeLimit, isPro: license.isPro)
                .tabItem { Label("Charging", systemImage: "bolt.batteryblock") }

            NotificationSettingsView(isPro: license.isPro)
                .tabItem { Label("Notifications", systemImage: "bell.badge") }

            LicenseSettingsView(license: license)
                .tabItem { Label("Pro", systemImage: "star") }

            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                Text("Stamina").font(.title3.weight(.semibold))
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .foregroundStyle(.secondary)
                Text("All data stays on this Mac.").font(.caption).foregroundStyle(.secondary)
                if let updates {
                    UpdateSection(updates: updates).padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 480, height: 560)
        .bringsWindowForward()
    }

    private func setLogin(_ on: Bool) {
        do {
            launchAtLogin = on
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

/// Hooks into the app's updater (Sparkle lives in the app target, not here).
public struct UpdateControls {
    public var canCheck: () -> Bool
    public var check: () -> Void
    public var automatic: Binding<Bool>
    public init(canCheck: @escaping () -> Bool, check: @escaping () -> Void, automatic: Binding<Bool>) {
        self.canCheck = canCheck; self.check = check; self.automatic = automatic
    }
}

struct UpdateSection: View {
    let updates: UpdateControls
    var body: some View {
        VStack(spacing: 6) {
            Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck())
            Toggle("Check automatically", isOn: updates.automatic).toggleStyle(.checkbox).font(.caption)
        }
    }
}

/// Links /usr/local/bin/stamina to the copy inside the app bundle, so app
/// updates keep the command current. Needs an admin password once.
struct CLIInstallRow: View {
    static let link = "/usr/local/bin/stamina"
    @State private var installed = CLIInstallRow.isInstalled
    @State private var error: String?

    static var bundled: String? {
        let p = Bundle.main.bundlePath + "/Contents/Helpers/stamina"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    static var isInstalled: Bool {
        guard let b = bundled else { return false }
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == b
    }

    var body: some View {
        if let bundled = Self.bundled {
            LabeledContent("Command-line tool") {
                if installed {
                    Text("Installed as `stamina`").foregroundStyle(.secondary)
                } else {
                    Button("Install…") { install(bundled) }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private func install(_ target: String) {
        let sh = "mkdir -p /usr/local/bin && ln -sf '\(target)' '\(Self.link)'"
        let script = "do shell script \"\(sh)\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err, (err[NSAppleScript.errorNumber] as? Int) != -128 {
            error = (err[NSAppleScript.errorMessage] as? String) ?? "Couldn't install the command."
        }
        installed = Self.isInstalled
    }
}

/// Developer installs only: a helper copied out by `make helper` doesn't follow
/// app updates, so offer to replace it with the one this app carries.
struct HelperUpdateRow: View {
    @State private var installer = HelperInstaller()
    @State private var outdated = false

    var body: some View {
        Group {
            if outdated {
                LabeledContent("Charge helper") {
                    Button("Update…") {
                        installer.updateDevHelper()
                        outdated = installer.devHelperOutdated
                    }
                }
                if let e = installer.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
        }
        .onAppear { installer.refresh(); outdated = installer.devHelperOutdated }
    }
}
