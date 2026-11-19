import AppKit
import BatteryUI
import SwiftUI

@main
struct BatteryToolkitApp: App {
    @State private var model = LiveModel()
    @State private var helper = HelperModel()
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent

    var body: some Scene {
        MenuBarExtra {
            PopoverContent(model: model, helper: helper)
        } label: {
            MenuBarLabel(state: model.state, style: style)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(chargeLimit: model.state.chargeLimit, helper: helper)
        }
    }
}

/// Wraps the popover so the model knows when someone is looking (fast sampling).
struct PopoverContent: View {
    let model: LiveModel
    let helper: HelperModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        var state = model.state
        state.helper = helper.status
        return PopoverView(state: state, actions: PopoverActions(
            openSettings: {
                NSApp.activate()
                openSettings()
            },
            quit: { NSApp.terminate(nil) }
        ))
        .onAppear { model.popoverOpen = true }
        .onDisappear { model.popoverOpen = false }
        .task {
            while !Task.isCancelled {
                await helper.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
