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
    @AppStorage(Notifier.digestKey) private var digest = true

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

            Section {
                toggle("Weekly summary", $digest,
                       detail: "Sunday evening: battery used, the biggest app, what your limit saved and battery health. Starts after a week of use.")
            }

            WatchedAppsSection(notifier: notifier)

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

/// "On battery, tell me when these apps use power."
struct WatchedAppsSection: View {
    let notifier: Notifier
    @AppStorage(Notifier.watchWattsKey) private var watts = 0.5
    @State private var apps: [String] = []
    @State private var adding = ""

    var body: some View {
        Section {
            ForEach(apps, id: \.self) { name in
                HStack {
                    AppIcon(path: LiveModel.bundleGuess(name))
                    Text(name)
                    Spacer()
                    Button { remove(name) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Stop watching \(name)")
                }
            }
            HStack {
                Picker("Add an app", selection: $adding) {
                    Text("Choose…").tag("")
                    ForEach(candidates, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: adding) { _, new in if !new.isEmpty { add(new); adding = "" } }
            }
            if !apps.isEmpty {
                Picker("Warn when it uses", selection: $watts) {
                    Text("Any power").tag(0.05)
                    Text("Over 0.5 W").tag(0.5)
                    Text("Over 1 W").tag(1.0)
                    Text("Over 3 W").tag(3.0)
                }
            }
        } header: {
            Text("Apps to watch on battery")
        } footer: {
            Text("Once per unplug, Stamina tells you when one of these apps is using power while you're on battery. Handy for Docker, virtual machines or a game launcher you forgot about.")
                .foregroundStyle(.secondary)
        }
        .onAppear { apps = notifier.watchedApps }
    }

    var candidates: [String] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        return Array(Set(running)).filter { !apps.contains($0) && $0 != "Stamina" }.sorted()
    }

    func add(_ name: String) {
        apps.append(name)
        notifier.watchedApps = apps
        if notifier.authorized != true { Task { await notifier.requestPermission() } }
    }

    func remove(_ name: String) {
        apps.removeAll { $0 == name }
        notifier.watchedApps = apps
    }
}
