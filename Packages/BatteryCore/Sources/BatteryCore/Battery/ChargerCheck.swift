import Foundation

/// A plain-language verdict on the charger and cable, from what USB-C Power
/// Delivery negotiated and how much power the Mac actually draws.
public struct ChargerCheck: Sendable, Equatable {
    public enum Verdict: String, Sendable, Equatable {
        case good, slow, phoneCharger, cableLimit, cantKeepUp, notPD
        public var isProblem: Bool { self != .good }
    }

    public var verdict: Verdict
    public var title: String
    public var detail: String
    /// What the charger agreed to supply, in watts.
    public var rated: Int?
    /// Highest voltage the charger offers, in volts.
    public var maxVolts: Double?

    /// Cables without an e-marker chip carry at most 3 A, which is 60 W at 20 V.
    static let unmarkedCableAmps = 3000

    public static func evaluate(adapter: AdapterInfo?, systemWatts: Double?, peakAdapterWatts: Double?,
                                adapterCut: Bool = false) -> ChargerCheck? {
        guard let a = adapter else { return nil }
        let rated = a.watts
        let top = a.profiles.max { $0.voltage < $1.voltage }
        let maxVolts = top.map { Double($0.voltage) / 1000 } ?? a.voltage.map { Double($0) / 1000 }
        let peak = peakAdapterWatts.map { " Your Mac has drawn up to \(Int($0.rounded())) W from it in the last day." } ?? ""
        func make(_ v: Verdict, _ t: String, _ d: String) -> ChargerCheck {
            ChargerCheck(verdict: v, title: t, detail: d, rated: rated, maxVolts: maxVolts)
        }

        if a.isWireless {
            return make(.good, "Wireless charger", "Charging over a wireless pad.\(peak)")
        }
        if let w = systemWatts, let r = rated, !adapterCut, w > Double(r) * 0.95 {
            return make(.cantKeepUp, "Charger can't keep up",
                        "Your Mac is using \(Int(w.rounded())) W but this charger supplies \(r) W, so the battery covers the rest. A stronger charger fixes this.")
        }
        let isPD = !a.profiles.isEmpty || (a.description?.localizedCaseInsensitiveContains("pd") ?? false)
        if !isPD {
            return make(.notPD, "Basic USB charger",
                        "This charger doesn't use USB-C Power Delivery, so the Mac only gets \(rated.map { "\($0) W" } ?? "a little power"). Any USB-C PD charger of 30 W or more is much faster.")
        }
        if let v = maxVolts, v < 19.5, let r = rated {
            return make(.phoneCharger, "Phone-size charger (\(r) W)",
                        "It tops out at \(Int(v)) V, so it can't reach the 20 V a Mac charges best at. Expect slow charging, and draining under heavy use.")
        }
        if let t = top, t.voltage >= 19_500, abs(t.maxCurrent - unmarkedCableAmps) <= 50, let r = rated, r <= 61 {
            return make(.cableLimit, "Capped at 60 W",
                        "The charger offers 3 A at 20 V. If your charger is rated above 60 W, the cable is the limit: USB-C cables without an e-marker chip carry at most 60 W. A 100 W or 240 W cable lifts it.\(peak)")
        }
        if let r = rated, r < 30 {
            return make(.slow, "Slow charger (\(r) W)",
                        "It works, but a 30 W or stronger USB-C charger fills the battery noticeably faster.\(peak)")
        }
        let label = rated.map { "\($0) W USB-C charger" } ?? "USB-C charger"
        return make(.good, label, "Delivering \(maxVolts.map { "\(Int($0)) V" } ?? "full power"). Enough for this Mac.\(peak)")
    }
}
