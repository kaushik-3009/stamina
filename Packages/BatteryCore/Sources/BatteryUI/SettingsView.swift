import BatteryCore
import ServiceManagement
import SwiftUI

public enum SettingsKeys {
    public static let menuBarStyle = "menuBarStyle"
}

public struct SettingsView: View {
    let chargeLimit: NativeChargeLimit?
    let helper: HelperModel
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    public init(chargeLimit: NativeChargeLimit?, helper: HelperModel) {
        self.chargeLimit = chargeLimit
        self.helper = helper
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
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            ChargingSettingsView(helper: helper, nativeLimit: chargeLimit)
            .tabItem { Label("Charging", systemImage: "bolt.batteryblock") }

            VStack(spacing: 6) {
                Image(systemName: "battery.100percent.bolt").font(.system(size: 40)).foregroundStyle(.green)
                Text("Battery Toolkit").font(.title3.weight(.semibold))
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .foregroundStyle(.secondary)
                Text("All data stays on this Mac.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 460, height: 400)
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
