import AppIntents
import BatteryCore
import ChargeControl
import Foundation
import Licensing

// Shortcuts / Siri / Spotlight actions. They run in the app's process without
// opening any window; charge control goes through the privileged helper.

enum StaminaIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noBattery
    case helperMissing
    case needsPro(String)
    case helper(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noBattery: "This Mac has no battery."
        case .helperMissing: "Charge control isn't set up. Open Stamina → Settings → Charging to install the helper."
        case .needsPro(let f): "\(f) is a Stamina Pro feature."
        case .helper(let m): "Stamina couldn't change charging: \(m)"
        }
    }
}

/// Read-modify-write of the helper's config.
enum ChargeControlBridge {
    static func update(_ change: (inout ChargeConfig) -> Void) async throws -> HelperStatus {
        let client = HelperClient()
        let status: HelperStatus
        do { status = try await client.status() } catch { throw StaminaIntentError.helperMissing }
        var config = status.config
        change(&config)
        do { try await client.apply(config) } catch { throw StaminaIntentError.helper("\(error)") }
        return (try? await client.status()) ?? status
    }

    static func requirePro(_ feature: ProFeature) throws {
        guard LicenseStore().plan().allows(feature) else { throw StaminaIntentError.needsPro(feature.title) }
    }
}

struct GetBatteryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Battery Status"
    static let description = IntentDescription("Returns the battery percentage and whether it's charging.")

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let b = try? BatteryReader().snapshot() else { throw StaminaIntentError.noBattery }
        let state: String
        if !b.externalConnected {
            state = b.timeToEmpty.map { "on battery, about \(Self.duration($0)) left" } ?? "on battery"
        } else if b.isCharging {
            state = b.timeToFull.map { "charging, full in about \(Self.duration($0))" } ?? "charging"
        } else {
            state = "plugged in, not charging"
        }
        return .result(value: b.percent, dialog: "Battery is at \(b.percent)%, \(state).")
    }

    static func duration(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

struct SetChargeLimitIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Charge Limit"
    static let description = IntentDescription("Stops charging at the given percentage. Use 100 to charge fully.")

    @Parameter(title: "Limit", default: 80, inclusiveRange: (50, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary { Summary("Set charge limit to \(\.$limit)%") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ChargeControlBridge.update { $0.limit = limit }
        return .result(dialog: limit >= 100 ? "Charge limit is off — charging to 100%." : "Charge limit set to \(limit)%.")
    }
}

struct ChargeToFullIntent: AppIntent {
    static let title: LocalizedStringResource = "Charge to Full"
    static let description = IntentDescription("Turns the charge limit off so the battery charges to 100%.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ChargeControlBridge.update { $0.limit = 100; $0.dischargeTo = nil }
        return .result(dialog: "Charging to 100%.")
    }
}

struct DischargeIntent: AppIntent {
    static let title: LocalizedStringResource = "Discharge Battery"
    static let description = IntentDescription("Runs from the battery while plugged in until it reaches the given level. Stamina Pro.")

    @Parameter(title: "Down to", default: 50, inclusiveRange: (15, 95))
    var target: Int

    static var parameterSummary: some ParameterSummary { Summary("Discharge to \(\.$target)%") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try ChargeControlBridge.requirePro(.discharge)
        _ = try await ChargeControlBridge.update { $0.dischargeTo = target }
        return .result(dialog: "Discharging to \(target)%.")
    }
}

enum MagSafeLight: String, AppEnum {
    case on, off
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "MagSafe Light"
    static let caseDisplayRepresentations: [MagSafeLight: DisplayRepresentation] = [
        .on: "On (macOS controls it)", .off: "Off",
    ]
}

struct SetMagSafeLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Set MagSafe Light"
    static let description = IntentDescription("Turns the MagSafe charging light off, or hands it back to macOS. Stamina Pro.")

    @Parameter(title: "Light", default: .off)
    var light: MagSafeLight

    static var parameterSummary: some ParameterSummary { Summary("Turn MagSafe light \(\.$light)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try ChargeControlBridge.requirePro(.ledControl)
        _ = try await ChargeControlBridge.update { $0.led = light == .off ? .off : .system }
        return .result(dialog: light == .off ? "MagSafe light is off." : "MagSafe light is back to normal.")
    }
}

struct StaminaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetBatteryStatusIntent(),
                    phrases: ["What's my battery in \(.applicationName)", "\(.applicationName) battery status"],
                    shortTitle: "Battery Status", systemImageName: "battery.75percent")
        AppShortcut(intent: SetChargeLimitIntent(),
                    phrases: ["Set charge limit in \(.applicationName)", "Limit charging with \(.applicationName)"],
                    shortTitle: "Set Charge Limit", systemImageName: "bolt.batteryblock")
        AppShortcut(intent: ChargeToFullIntent(),
                    phrases: ["Charge to full with \(.applicationName)", "\(.applicationName) charge to 100%"],
                    shortTitle: "Charge to Full", systemImageName: "battery.100percent.bolt")
        AppShortcut(intent: DischargeIntent(),
                    phrases: ["Discharge battery with \(.applicationName)"],
                    shortTitle: "Discharge", systemImageName: "arrow.down.to.line")
        AppShortcut(intent: SetMagSafeLightIntent(),
                    phrases: ["Turn off MagSafe light with \(.applicationName)"],
                    shortTitle: "MagSafe Light", systemImageName: "lightbulb")
    }
}
