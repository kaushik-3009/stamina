import AppKit
import BatteryCore
import BatteryUI
import SwiftUI

@main
struct StaminaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = LiveModel()
    @State private var helper = HelperModel()
    @State private var license = LicenseModel()
    @State private var installer = HelperInstaller()
    @State private var updater = Updater()
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent

    init() { LegacyMigration.run() }

    var body: some Scene {
        MenuBarExtra {
            PopoverContent(model: model, helper: helper, license: license)
        } label: {
            MenuBarItem(model: model, helper: helper, style: style)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(chargeLimit: model.state.chargeLimit, helper: helper, license: license,
                         updates: updater.controls)
        }

        Window("Stamina", id: WindowIDs.dashboard) {
            DashboardWindow(model: model, helper: helper, license: license)
        }
        .defaultSize(width: 1040, height: 720)

        Window("Battery Report", id: WindowIDs.report) {
            ReportWindow(model: model, license: license)
        }
        .defaultSize(width: 760, height: 860)

        Window("Welcome to Stamina", id: WindowIDs.onboarding) {
            OnboardingContent(installer: installer, license: license)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }
}

/// The menu bar label; also opens the setup assistant on first launch.
struct MenuBarItem: View {
    let model: LiveModel
    let helper: HelperModel
    let style: MenuBarStyle
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKeys.onboardingDone) private var onboardingDone = false

    var body: some View {
        MenuBarLabel(state: model.state, style: style)
            .task {
                if !onboardingDone {
                    NSApp.activate()
                    openWindow(id: WindowIDs.onboarding)
                }
                if onboardingDone { await HelperUpdatePrompt.offerIfNeeded() }
                // Once a minute: helper state for the menu bar, and macOS's
                // Charge Limit kept in step with boosts and top-ups.
                while !Task.isCancelled {
                    await helper.refresh()
                    model.helperStatus = helper.status
                    await helper.reconcileAppleLimit()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: URLCommands.received)) { note in
                guard let url = note.object as? URL else { return }
                Task {
                    let open = await URLCommands.run(url, helper: helper)
                    model.helperStatus = helper.status
                    if open {
                        NSApp.activate()
                        openWindow(id: WindowIDs.dashboard)
                    }
                }
            }
    }
}

struct OnboardingContent: View {
    let installer: HelperInstaller
    let license: LicenseModel
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(SettingsKeys.onboardingDone) private var onboardingDone = false

    var body: some View {
        OnboardingView(installer: installer, license: license) {
            onboardingDone = true
            dismissWindow(id: WindowIDs.onboarding)
        }
    }
}

/// Wraps the popover so the model knows when someone is looking (fast sampling).
struct PopoverContent: View {
    let model: LiveModel
    let helper: HelperModel
    let license: LicenseModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        var state = model.state
        state.isPro = license.isPro
        if case .pro = license.plan { state.planLabel = nil } else { state.planLabel = license.plan.shortLabel }
        return PopoverView(state: state, actions: AppActions.make(
            model: model, helper: helper, openWindow: openWindow, openSettings: openSettings))
        .onAppear {
            model.popoverOpen = true
            license.refresh()
        }
        .onDisappear { model.popoverOpen = false }
        .task {
            while !Task.isCancelled {
                await helper.refresh()
                model.helperStatus = helper.status
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

@MainActor
enum AppActions {
    static func make(model: LiveModel, helper: HelperModel, openWindow: OpenWindowAction,
                     openSettings: OpenSettingsAction) -> PopoverActions {
        var a = PopoverActions(
            openSettings: {
                openSettings()
                WindowFocus.focusSettings()
            },
            quit: { NSApp.terminate(nil) },
            quitApp: { name in
                NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.terminate()
            },
            boost: { target in
                Task {
                    await helper.update { c in
                        c.boost = target.map { .init(target: $0, until: Date().addingTimeInterval(24 * 3600)) }
                    }
                    model.helperStatus = helper.status
                }
            },
            openReport: {
                NSApp.activate()
                openWindow(id: WindowIDs.report)
            },
            keyboardLightOff: { KeyboardBacklight.shared.setBrightness(0) },
            topUp: { target, until in
                Task {
                    await helper.update { c in c.boost = .init(target: target, until: until) }
                    model.helperStatus = helper.status
                }
            },
            openDashboard: {
                NSApp.activate()
                openWindow(id: WindowIDs.dashboard)
            }
        )
        a.appDetail = { model.appDetail($0) }
        a.exportCSV = { kind in CSVSaver.save(model.exportCSV(kind), kind: kind) }
        return a
    }
}

/// The full window. Shows a Dock icon while open, like a normal app window.
struct DashboardWindow: View {
    let model: LiveModel
    let helper: HelperModel
    let license: LicenseModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        var state = model.state
        state.isPro = license.isPro
        return DashboardView(state: state, actions: AppActions.make(
            model: model, helper: helper, openWindow: openWindow, openSettings: openSettings), helper: helper)
        .bringsWindowForward()
        .onAppear {
            model.windowOpen = true
            NSApp.setActivationPolicy(.regular)
            license.refresh()
            model.refreshReport()
        }
        .onDisappear {
            model.windowOpen = false
            NSApp.setActivationPolicy(.accessory)
        }
        .task {
            while !Task.isCancelled {
                await helper.refresh()
                model.helperStatus = helper.status
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

/// The Battery Report window; asks the model to build the report when opened.
struct ReportWindow: View {
    let model: LiveModel
    let license: LicenseModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ReportView(state: model.state, isPro: license.isPro) {
            openSettings()
            WindowFocus.focusSettings()
        }
        .task { model.refreshReport() }
    }
}

/// After an app update, a developer-installed helper (`make helper`) is left
/// behind. Offer to bring it up to date once per new helper build.
@MainActor
enum HelperUpdatePrompt {
    static let declinedKey = "helperUpdateDeclined"

    static func offerIfNeeded() async {
        let installer = HelperInstaller()
        guard installer.devHelperOutdated else { return }
        let id = installer.bundledHelperID
        guard UserDefaults.standard.string(forKey: declinedKey) != id else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Update the charge helper?"
        alert.informativeText = "This version of Stamina comes with a newer charge helper. Updating it asks for your password once."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else {
            UserDefaults.standard.set(id, forKey: declinedKey)
            return
        }
        if !installer.updateDevHelper(), let e = installer.error {
            let fail = NSAlert()
            fail.messageText = "Couldn't update the helper"
            fail.informativeText = e
            fail.runModal()
        }
    }
}
