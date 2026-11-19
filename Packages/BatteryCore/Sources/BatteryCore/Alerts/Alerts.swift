import Foundation

/// Opt-in notifications. Pure logic: the app feeds readings in and delivers
/// whatever comes out. Every alert fires once per event (not every tick).
public enum AlertKind: String, CaseIterable, Sendable, Codable {
    case lowBattery, limitReached, runawayApp, hotBattery

    public var title: String {
        switch self {
        case .lowBattery: "Low battery"
        case .limitReached: "Charge limit reached"
        case .runawayApp: "An app is draining the battery"
        case .hotBattery: "Battery is hot"
        }
    }
}

public struct AlertInput: Sendable {
    public var percent: Int
    public var pluggedIn: Bool
    public var limit: Int                       // effective limit, 100 = none
    public var temperature: Double?
    public var heatLimit: Int?                  // helper's heat protection, if on
    public var runaway: (name: String, detail: String)?
    public var minutesLeft: Int?
    public var now: Date

    public init(percent: Int, pluggedIn: Bool, limit: Int, temperature: Double? = nil, heatLimit: Int? = nil,
                runaway: (name: String, detail: String)? = nil, minutesLeft: Int? = nil, now: Date = Date()) {
        self.percent = percent; self.pluggedIn = pluggedIn; self.limit = limit; self.temperature = temperature
        self.heatLimit = heatLimit; self.runaway = runaway; self.minutesLeft = minutesLeft; self.now = now
    }
}

public struct Alert: Sendable, Equatable {
    public var kind: AlertKind
    public var id: String
    public var title: String
    public var body: String
    public init(kind: AlertKind, id: String, title: String, body: String) {
        self.kind = kind; self.id = id; self.title = title; self.body = body
    }
}

public struct AlertState: Sendable, Codable, Equatable {
    var lowFired = false
    var criticalFired = false
    var limitFired = false
    var lastRunaway: [String: Date] = [:]
    var lastHot: Date?
    public init() {}
}

public enum AlertEngine {
    public static let criticalPercent = 10
    public static let defaultHotC = 40
    static let runawayCooldown: TimeInterval = 6 * 3600
    static let hotCooldown: TimeInterval = 2 * 3600

    public static func evaluate(_ i: AlertInput, enabled: Set<AlertKind>, lowThreshold: Int,
                                state: inout AlertState) -> [Alert] {
        var out: [Alert] = []
        let left = i.minutesLeft.map { " · about \(fmt($0)) left" } ?? ""

        // Low battery: threshold, then a second, final warning at 10%.
        if i.pluggedIn || i.percent >= lowThreshold + 5 { state.lowFired = false; state.criticalFired = false }
        if enabled.contains(.lowBattery), !i.pluggedIn {
            if i.percent <= criticalPercent, !state.criticalFired {
                state.criticalFired = true; state.lowFired = true
                out.append(Alert(kind: .lowBattery, id: "low-critical", title: "Battery at \(i.percent)%",
                                 body: "Plug in soon\(left)."))
            } else if i.percent <= lowThreshold, !state.lowFired {
                state.lowFired = true
                out.append(Alert(kind: .lowBattery, id: "low", title: "Battery at \(i.percent)%",
                                 body: "Time to find a charger\(left)."))
            }
        }

        // Limit reached: once per plug-in.
        if !i.pluggedIn { state.limitFired = false }
        if enabled.contains(.limitReached), i.pluggedIn, i.limit < 100, i.percent >= i.limit, !state.limitFired {
            state.limitFired = true
            out.append(Alert(kind: .limitReached, id: "limit", title: "Charged to \(i.percent)%",
                             body: "Stopped at your \(i.limit)% limit to protect the battery. You can unplug any time."))
        }

        // Runaway app: at most every 6 h per app.
        if enabled.contains(.runawayApp), let r = i.runaway, !i.pluggedIn {
            if state.lastRunaway[r.name].map({ i.now.timeIntervalSince($0) > runawayCooldown }) ?? true {
                state.lastRunaway[r.name] = i.now
                out.append(Alert(kind: .runawayApp, id: "runaway-\(r.name)", title: "\(r.name) is draining your battery",
                                 body: r.detail))
            }
        }

        // Hot battery: at most every 2 h.
        let hot = Double(i.heatLimit ?? defaultHotC)
        if enabled.contains(.hotBattery), let t = i.temperature, t >= hot,
           state.lastHot.map({ i.now.timeIntervalSince($0) > hotCooldown }) ?? true {
            state.lastHot = i.now
            let paused = i.heatLimit != nil && i.pluggedIn ? " Charging is paused until it cools down." : ""
            out.append(Alert(kind: .hotBattery, id: "hot", title: "Battery is hot (\(Int(t.rounded())) °C)",
                             body: "Heat wears batteries fastest — give it some air.\(paused)"))
        }
        return out
    }

    static func fmt(_ m: Int) -> String { m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min" }
}
