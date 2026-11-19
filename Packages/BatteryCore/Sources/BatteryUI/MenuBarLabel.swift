import SwiftUI

public enum MenuBarStyle: String, CaseIterable, Identifiable, Sendable {
    case percent, watts, both, icon
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .percent: "Percentage"
        case .watts: "Power (W)"
        case .both: "Percentage and power"
        case .icon: "Icon only"
        }
    }
}

public struct MenuBarLabel: View {
    let state: DashboardState
    let style: MenuBarStyle

    public init(state: DashboardState, style: MenuBarStyle) {
        self.state = state; self.style = style
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            if !text.isEmpty { Text(text).monospacedDigit() }
        }
    }

    var text: String {
        let pct = state.battery.map { "\($0.percent)%" } ?? ""
        let w = state.systemWatts.map { String(format: "%.1fW", $0) } ?? ""
        switch style {
        case .percent: return pct
        case .watts: return w
        case .both: return [pct, w].filter { !$0.isEmpty }.joined(separator: " ")
        case .icon: return ""
        }
    }

    var symbol: String {
        guard let b = state.battery else { return "battery.0percent" }
        if b.isCharging { return "battery.100percent.bolt" }
        if b.externalConnected { return "powerplug.fill" }
        switch b.percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
