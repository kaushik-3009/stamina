import AppKit
import BatteryCore
import BatteryUI
import SwiftUI

@main
struct StaminaApp: App {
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
            MenuBarItem(state: model.state, style: style)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(chargeLimit: model.state.chargeLimit, helper: helper, license: license,
                         updates: updater.controls)
        }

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
    let state: DashboardState
    let style: MenuBarStyle
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKeys.onboardingDone) private var onboardingDone = false

    var body: some View {
        MenuBarLabel(state: state, style: style)
            .task {
                if !onboardingDone {
                    NSApp.activate()
                    openWindow(id: WindowIDs.onboarding)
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
        return PopoverView(state: state, actions: PopoverActions(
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
            }
        ))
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
