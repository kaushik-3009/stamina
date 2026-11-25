import SwiftUI

public enum MenuBarStyle: String, CaseIterable, Identifiable, Sendable {
    case percent, inside, timeLeft, watts, both, icon
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .percent: "Percentage"
        case .inside: "Percentage inside the battery"
        case .timeLeft: "Time left"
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
        HStack(spacing: 4) {
            if let key = glyphKey {
                Image(nsImage: MenuBarGlyph.image(key))
            } else {
                Image(systemName: "battery.0percent")
            }
            if !text.isEmpty { Text(text).monospacedDigit() }
        }
    }

    var glyphKey: MenuBarGlyph.Key? {
        guard let b = state.battery else { return nil }
        let badge: MenuBarGlyph.Badge
        switch state.mode {
        case .charging: badge = .charging
        case .holding, .full, .sailing: badge = .paused
        case .onBattery: badge = .none
        }
        let limit = state.effectiveLimit < 100 ? state.effectiveLimit : nil
        return .init(percent: b.percent, limit: limit, badge: badge, low: b.percent <= 10 && !state.isPluggedIn,
                     inside: style == .inside)
    }

    /// Everything the label shows for this style. The label only redraws when it
    /// changes, since each redraw of a menu bar label costs memory SwiftUI keeps.
    public static func signature(_ state: DashboardState, style: MenuBarStyle) -> String {
        let l = MenuBarLabel(state: state, style: style)
        return "\(String(describing: l.glyphKey))|\(l.text)"
    }

    /// "3:05", compact like macOS's own time remaining.
    static func clock(_ m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }

    var text: String {
        let pct = state.battery.map { "\($0.percent)%" } ?? ""
        let w = state.systemWatts.map { String(format: "%.1fW", $0) } ?? ""
        switch style {
        case .percent: return pct
        case .watts: return w
        case .both: return [pct, w].filter { !$0.isEmpty }.joined(separator: " ")
        case .icon, .inside: return ""
        case .timeLeft:
            switch state.mode {
            case .onBattery: return (state.timeLeft?.minutes ?? state.battery?.timeToEmpty).map(Self.clock) ?? pct
            case .charging: return (state.timeToLimit ?? state.battery?.timeToFull).map(Self.clock) ?? pct
            default: return pct
            }
        }
    }
}
