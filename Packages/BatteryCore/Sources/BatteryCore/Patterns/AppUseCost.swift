import Foundation

/// What an hour of using an app costs: its energy over the week divided by
/// the time it was in front. Background work counts, since it comes with the app.
public struct AppUseCost: Sendable, Equatable {
    public var app: String
    public var hoursUsed: Double
    public var energyWh: Double
    /// Watts per hour in front.
    public var wattsPerHour: Double { hoursUsed > 0 ? energyWh / hoursUsed : 0 }

    public init(app: String, hoursUsed: Double, energyWh: Double) {
        self.app = app; self.hoursUsed = hoursUsed; self.energyWh = energyWh
    }

    /// Apps used at least `minHours`, costliest per hour first.
    public static func build(apps: [AppTotal], focusSeconds: [String: Int], minHours: Double = 0.5) -> [AppUseCost] {
        let energy = Dictionary(apps.map { ($0.app, $0.joules / 3600) }, uniquingKeysWith: +)
        return focusSeconds.compactMap { app, sec in
            let h = Double(sec) / 3600
            guard h >= minHours, let wh = energy[app], wh > 0 else { return nil }
            return AppUseCost(app: app, hoursUsed: h, energyWh: wh)
        }
        .sorted { $0.wattsPerHour > $1.wattsPerHour }
    }
}
