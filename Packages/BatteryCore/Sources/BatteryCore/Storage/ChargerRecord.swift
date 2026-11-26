import Foundation

/// A charger this Mac has used, remembered by its name and rated watts.
public struct ChargerRecord: Sendable, Equatable, Identifiable {
    public var name: String
    public var watts: Int
    public var wireless: Bool
    public var firstSeen: Date
    public var lastSeen: Date
    /// Most power seen drawn from it.
    public var peakWatts: Double
    public var sessions: Int

    public init(name: String, watts: Int, wireless: Bool = false, firstSeen: Date = Date(), lastSeen: Date = Date(),
                peakWatts: Double = 0, sessions: Int = 1) {
        self.name = name; self.watts = watts; self.wireless = wireless; self.firstSeen = firstSeen
        self.lastSeen = lastSeen; self.peakWatts = peakWatts; self.sessions = sessions
    }

    public var key: String { "\(name)|\(watts)|\(wireless ? 1 : 0)" }
    public var id: String { key }

    /// "96 W USB-C Power Adapter", or "60 W charger".
    public var label: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty || n.lowercased() == "pd charger" || n.lowercased() == "usb-c" { return "\(watts) W charger" }
        return n.contains("\(watts)") ? n : "\(watts) W \(n)"
    }

    public static func from(_ a: AdapterInfo, peak: Double?) -> ChargerRecord? {
        guard let w = a.watts, w > 0 else { return nil }
        return ChargerRecord(name: a.description ?? "", watts: w, wireless: a.isWireless, peakWatts: peak ?? 0)
    }
}
