import AppKit
import BatteryCore
import SwiftUI

struct NotificationSettingsView: View {
    let isPro: Bool
    @State private var notifier = Notifier.shared
    @AppStorage(Notifier.key(.lowBattery)) private var low = false
    @AppStorage(Notifier.key(.limitReached)) private var limit = false
    @AppStorage(Notifier.key(.runawayApp)) private var runaway = false
    @AppStorage(Notifier.key(.hotBattery)) private var hot = false
    @AppStorage(Notifier.thresholdKey) private var threshold = 20

    var body: some View {
        Form {
            Section {
                toggle("Low battery", $low, detail: "At \(threshold)%, and again at \(AlertEngine.criticalPercent)%.")
                if low {
                    Stepper("Warn at \(threshold)%", value: $threshold, in: 15...50, step: 5)
                }
                toggle("Charge limit reached", $limit, detail: "Once each time you plug in.")
                HStack {
                    toggle("App draining the battery", $runaway, detail: "When one app uses a lot of power on battery.")
                        .disabled(!isPro)
                    if !isPro { ProBadge() }
                }
                toggle("Battery is hot", $hot, detail: "At \(AlertEngine.defaultHotC) °C, or your heat-protection limit.")
            } footer: {
                Text("Each alert fires once per event, never repeatedly.").foregroundStyle(.secondary)
            }

            if notifier.authorized == false {
                Section {
                    Label("Notifications are turned off for Stamina in System Settings.", systemImage: "bell.slash")
                    Button("Open Notification Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            } else if notifier.authorized == true {
                Section { Button("Send a test notification") { notifier.sendTest() } }
            }
        }
        .formStyle(.grouped)
        .task { await notifier.refreshAuthorization() }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>, detail: String) -> some View {
        Toggle(isOn: Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            if on, notifier.authorized != true { Task { await notifier.requestPermission() } }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
