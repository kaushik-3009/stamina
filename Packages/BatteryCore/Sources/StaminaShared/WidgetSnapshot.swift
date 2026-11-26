import Foundation

/// What the widget shows. The app writes it; the sandboxed widget only reads it
/// (via a read-only file exception for ~/Library/Application Support/Stamina/Widget).
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable { case charging, onBattery, held, full, sailing }

    public struct App: Codable, Sendable, Equatable {
        public var name: String
        public var watts: Double
        /// PNG file name inside the widget folder (the widget can't read other apps' bundles).
        public var icon: String?
        public init(name: String, watts: Double, icon: String? = nil) { self.name = name; self.watts = watts; self.icon = icon }
    }

    public struct Point: Codable, Sendable, Equatable {
        public var t: Date
        public var p: Int
        public init(t: Date, p: Int) { self.t = t; self.p = p }
    }

    public var updated: Date
    public var percent: Int
    public var mode: Mode
    public var status: String            // "On battery · 4 h 10 m left"
    public var minutesLeft: Int?         // to empty (on battery) or to limit/full (charging)
    public var watts: Double?            // system draw
    public var limit: Int
    public var topApps: [App]
    // Added later; optional so older files still decode.
    public var health: Double?           // 0…1
    public var cycles: Int?
    public var temperature: Double?      // °C
    public var adapterWatts: Double?
    public var insight: String?          // most important insight title
    public var history: [Point]?         // last 24 h, ~15 min apart
    public var week: Week?

    /// The last seven days, for the larger widgets.
    public struct Week: Codable, Sendable, Equatable {
        /// Hours held below full on the charger.
        public var heldHours: Double
        /// Battery used, in full charges, and what the whole Mac used (Wh).
        public var charges: Double?
        public var macWh: Double?
        public var topApp: String?
        public init(heldHours: Double, charges: Double?, macWh: Double?, topApp: String?) {
            self.heldHours = heldHours; self.charges = charges; self.macWh = macWh; self.topApp = topApp
        }
    }

    public init(updated: Date, percent: Int, mode: Mode, status: String, minutesLeft: Int?,
                watts: Double?, limit: Int, topApps: [App], health: Double? = nil, cycles: Int? = nil,
                temperature: Double? = nil, adapterWatts: Double? = nil, insight: String? = nil,
                history: [Point]? = nil) {
        self.updated = updated; self.percent = percent; self.mode = mode; self.status = status
        self.minutesLeft = minutesLeft; self.watts = watts; self.limit = limit; self.topApps = topApps
        self.health = health; self.cycles = cycles; self.temperature = temperature
        self.adapterWatts = adapterWatts; self.insight = insight; self.history = history
    }

    /// Same content apart from the timestamp — used to skip pointless rewrites.
    public func sameContent(as o: WidgetSnapshot) -> Bool {
        var a = self, b = o
        a.updated = .distantPast; b.updated = .distantPast
        a.history = nil; b.history = nil
        if let w1 = a.watts, let w2 = b.watts, abs(w1 - w2) < 1 { a.watts = nil; b.watts = nil }
        a.topApps = a.topApps.map { .init(name: $0.name, watts: ($0.watts * 2).rounded() / 2, icon: $0.icon) }
        b.topApps = b.topApps.map { .init(name: $0.name, watts: ($0.watts * 2).rounded() / 2, icon: $0.icon) }
        a.temperature = a.temperature.map { $0.rounded() }; b.temperature = b.temperature.map { $0.rounded() }
        a.adapterWatts = nil; b.adapterWatts = nil
        return a == b
    }

    /// Projected percent at `date`, assuming the current rate continues.
    public func projectedPercent(at date: Date) -> Int {
        guard let m = minutesLeft, m > 0 else { return percent }
        let elapsed = date.timeIntervalSince(updated) / 60
        switch mode {
        case .onBattery:
            return max(0, Int((Double(percent) * (1 - elapsed / Double(m))).rounded()))
        case .charging:
            let gap = Double(limit - percent)
            return min(limit, percent + Int((gap * min(1, elapsed / Double(m))).rounded()))
        default:
            return percent
        }
    }

    // MARK: Storage

    /// The real home folder — inside the widget's sandbox `homeDirectory` points
    /// at the container, so resolve it from the password database.
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static var folder: URL {
        realHome.appending(path: "Library/Application Support/Stamina/Widget", directoryHint: .isDirectory)
    }

    public static var fileURL: URL { folder.appending(path: "snapshot.json") }

    public static func iconURL(_ name: String) -> URL { folder.appending(path: "icons/\(name)") }

    public static func load(from url: URL = fileURL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        try e.encode(self).write(to: url, options: .atomic)
    }

    public static let placeholder: WidgetSnapshot = {
        let now = Date()
        let hist = (0..<48).map { i -> Point in
            let h = Double(47 - i) / 2            // hours ago
            let p = h > 14 ? 80 : h > 9 ? Int(80 - (14 - h) * 3) : h > 7 ? Int(65 + (9 - h) * 7) : Int(79 - (7 - h) * 1)
            return Point(t: now.addingTimeInterval(-h * 3600), p: max(5, min(100, p)))
        }
        let snap = WidgetSnapshot(
            updated: now, percent: 72, mode: .onBattery, status: "On battery · 5 h 20 m left",
            minutesLeft: 320, watts: 6.4, limit: 80,
            topApps: [.init(name: "Safari", watts: 1.8), .init(name: "Xcode", watts: 1.1), .init(name: "Mail", watts: 0.3)],
            health: 0.94, cycles: 212, temperature: 31, insight: "Safari is using a lot of power", history: hist)
        var p = snap
        p.week = Week(heldHours: 34, charges: 2.4, macWh: 310, topApp: "Safari")
        return p
    }()
}
