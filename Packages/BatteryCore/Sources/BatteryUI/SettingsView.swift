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
}

public struct SettingsView: View {
    let chargeLimit: NativeChargeLimit?
    let helper: HelperModel
    let license: LicenseModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    public init(chargeLimit: NativeChargeLimit?, helper: HelperModel, license: LicenseModel) {
        self.chargeLimit = chargeLimit
        self.helper = helper
        self.license = license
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
            }
            .formStyle(.grouped)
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
