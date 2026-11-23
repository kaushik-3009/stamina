import AppIntents
import StaminaShared
import SwiftUI
import WidgetKit

// Control Center controls. The widget extension is sandboxed and can't talk to
// the charge helper, so each control opens a stamina:// link that the running
// app carries out.

@available(macOS 26.0, *)
struct ChargeLimitControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.getstamina.control.limit", provider: LimitProvider()) { on in
            ControlWidgetToggle("Charge Limit", isOn: on, action: SetChargeLimitControlIntent()) { isOn in
                Label(isOn ? "Limit on" : "Limit off", systemImage: isOn ? "bolt.batteryblock.fill" : "bolt.batteryblock")
            }
        }
        .displayName("Charge Limit")
        .description("Turn Stamina's charge limit on or off.")
    }

    struct LimitProvider: ControlValueProvider {
        var previewValue: Bool { true }
        func currentValue() async throws -> Bool { (WidgetSnapshot.load()?.limit ?? 100) < 100 }
    }
}

@available(macOS 26.0, *)
struct ChargeFullControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.getstamina.control.full") {
            ControlWidgetButton(action: OpenStaminaLinkIntent(command: "full")) {
                Label("Charge to 100%", systemImage: "battery.100percent.bolt")
            }
        }
        .displayName("Charge to 100% Once")
        .description("Charge fully for the next 24 hours, then return to your limit. Press again to cancel.")
    }
}

@available(macOS 26.0, *)
struct OpenStaminaControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.getstamina.control.open") {
            ControlWidgetButton(action: OpenStaminaLinkIntent(command: "open")) {
                Label("Stamina", systemImage: "gauge.with.dots.needle.33percent")
            }
        }
        .displayName("Open Stamina")
        .description("Opens the Stamina window.")
    }
}

struct SetChargeLimitControlIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Turn Charge Limit On or Off"
    static let isDiscoverable = false

    @Parameter(title: "On")
    var value: Bool

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "stamina://limit/\(value ? "on" : "off")")!))
    }
}

struct OpenStaminaLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Stamina Command"
    static let isDiscoverable = false

    @Parameter(title: "Command")
    var command: String

    init() {}
    init(command: String) { self.command = command }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "stamina://\(command)")!))
    }
}
