import AppKit
import BatteryUI
import SwiftUI

@main
struct BatteryToolkitApp: App {
    @State private var model = LiveModel()
    @AppStorage(SettingsKeys.menuBarStyle) private var style: MenuBarStyle = .percent

    var body: some Scene {
        MenuBarExtra {
            PopoverContent(model: model)
        } label: {
            MenuBarLabel(state: model.state, style: style)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(chargeLimit: model.state.chargeLimit)
        }
    }
}

/// Wraps the popover so the model knows when someone is looking (fast sampling).
struct PopoverContent: View {
    let model: LiveModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PopoverView(state: model.state, actions: PopoverActions(
            openSettings: {
                NSApp.activate()
                openSettings()
            },
            quit: { NSApp.terminate(nil) }
        ))
        .onAppear { model.popoverOpen = true }
        .onDisappear { model.popoverOpen = false }
    }
}
