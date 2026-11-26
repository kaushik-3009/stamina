import Foundation
import SQLite3

/// One row of history, written about once a minute.
public struct PowerSample: Sendable, Equatable {
    public var time: Date
    public var percent: Int
    public var isCharging: Bool
    public var externalConnected: Bool
    public var systemWatts: Double?
    public var batteryWatts: Double?       // negative = discharging
    public var adapterWatts: Double?
    public var temperature: Double?
    public var brightness: Double?         // 0–1
    public var gpuWatts: Double?
    public var externalDisplays: Int
    public var lidClosed: Bool
    public var lowPowerMode: Bool

    public init(time: Date, percent: Int, isCharging: Bool, externalConnected: Bool,
                systemWatts: Double? = nil, batteryWatts: Double? = nil, adapterWatts: Double? = nil,
                temperature: Double? = nil, brightness: Double? = nil, gpuWatts: Double? = nil,
                externalDisplays: Int = 0, lidClosed: Bool = false, lowPowerMode: Bool = false) {
        self.time = time; self.percent = percent; self.isCharging = isCharging
        self.externalConnected = externalConnected; self.systemWatts = systemWatts
        self.batteryWatts = batteryWatts; self.adapterWatts = adapterWatts; self.temperature = temperature
        self.brightness = brightness; self.gpuWatts = gpuWatts; self.externalDisplays = externalDisplays
        self.lidClosed = lidClosed; self.lowPowerMode = lowPowerMode
    }
}

/// Energy one app used during one minute.
public struct AppEnergy: Sendable, Equatable {
    public var time: Date
    public var app: String
    public var joules: Double
    public var cpuSeconds: Double
    public var wakeups: Int

    public init(time: Date, app: String, joules: Double, cpuSeconds: Double, wakeups: Int) {
        self.time = time; self.app = app; self.joules = joules; self.cpuSeconds = cpuSeconds; self.wakeups = wakeups
    }
}

public struct AppTotal: Sendable, Equatable {
    public let app: String
    public let joules: Double
    public let cpuSeconds: Double
    public let wakeups: Int
    public init(app: String, joules: Double, cpuSeconds: Double, wakeups: Int) {
        self.app = app; self.joules = joules; self.cpuSeconds = cpuSeconds; self.wakeups = wakeups
    }
}

public struct DischargeStats: Sendable, Equatable {
    public var watts: Double
    public var minutes: Int
    public init(watts: Double, minutes: Int) { self.watts = watts; self.minutes = minutes }
}

/// One sleep, recorded by the app on wake.
public struct SleepSession: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var percentStart: Int
    public var percentEnd: Int
    public var pluggedIn: Bool        // plugged in at either end → drain not meaningful
    public var wakeReason: String?
    /// Background (dark) wakes during the sleep, the seconds they kept the Mac
    /// up, and what caused most of them (from the system's sleep log).
    public var darkWakes: Int
    public var darkSeconds: Int
    public var wakeCause: String?
    /// The process or task that scheduled most of those wakes.
    public var wakeScheduler: String?

    public init(start: Date, end: Date, percentStart: Int, percentEnd: Int, pluggedIn: Bool, wakeReason: String?,
                darkWakes: Int = 0, darkSeconds: Int = 0, wakeCause: String? = nil, wakeScheduler: String? = nil) {
        self.start = start; self.end = end; self.percentStart = percentStart
        self.percentEnd = percentEnd; self.pluggedIn = pluggedIn; self.wakeReason = wakeReason
        self.darkWakes = darkWakes; self.darkSeconds = darkSeconds; self.wakeCause = wakeCause
        self.wakeScheduler = wakeScheduler
    }

    public var hours: Double { end.timeIntervalSince(start) / 3600 }
    public var percentPerHour: Double { hours > 0 ? Double(percentStart - percentEnd) / hours : 0 }
}

public enum HistoryStoreError: Error, CustomStringConvertible {
    case sqlite(String)
    public var description: String { switch self { case .sqlite(let m): "SQLite: \(m)" } }
}

/// One app's energy in one hour.
public struct AppHour: Sendable, Equatable {
    public var start: Date
    public var joules: Double
    public var cpuSeconds: Double
    public var wakeups: Int
    public init(start: Date, joules: Double, cpuSeconds: Double, wakeups: Int) {
        self.start = start; self.joules = joules; self.cpuSeconds = cpuSeconds; self.wakeups = wakeups
    }
}

/// Local history: minute-level rows for recent days, hourly rollups after that.
/// Typical size: ~1.5 MB per month of minute data. Not thread-safe; own it from one actor.
public final class HistoryStore {
    private var db: OpaquePointer?

    public static let schemaVersion: Int32 = 5

    /// Opens (or creates) the database. Pass nil for an in-memory store (tests, previews).
    public init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let path = url?.path ?? ":memory:"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else { throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;")
        try migrate()
    }

    deinit { sqlite3_close_v2(db) }

    /// Default location: ~/Library/Application Support/Stamina/history.sqlite
    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Stamina/history.sqlite")
    }

    private func migrate() throws {
        let version = try scalarInt("PRAGMA user_version") ?? 0
        guard version < Self.schemaVersion else { return }
        if version < 1 { try migrateV1() }
        if version < 2 { try migrateV2() }
        if version < 3 {
            try exec("""
            CREATE TABLE IF NOT EXISTS health_daily (
                day INTEGER PRIMARY KEY, health REAL NOT NULL, cycles INTEGER NOT NULL
            );
            """)
        }
        if version < 4 {
            try exec("""
            ALTER TABLE sleep_sessions ADD COLUMN dark_wakes INTEGER NOT NULL DEFAULT 0;
            ALTER TABLE sleep_sessions ADD COLUMN dark_secs INTEGER NOT NULL DEFAULT 0;
            ALTER TABLE sleep_sessions ADD COLUMN wake_cause TEXT;
            CREATE TABLE IF NOT EXISTS app_focus (
                ts INTEGER NOT NULL, app TEXT NOT NULL, seconds INTEGER NOT NULL, PRIMARY KEY (ts, app)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS unplugs (ts INTEGER PRIMARY KEY, percent INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS chargers (
                key TEXT PRIMARY KEY, name TEXT NOT NULL, watts INTEGER NOT NULL, first_seen INTEGER NOT NULL,
                last_seen INTEGER NOT NULL, peak_mw INTEGER NOT NULL DEFAULT 0, sessions INTEGER NOT NULL DEFAULT 1,
                wireless INTEGER NOT NULL DEFAULT 0
            );
            """)
        }
        if version < 5 {
            try exec("ALTER TABLE sleep_sessions ADD COLUMN wake_by TEXT")
        }
        try exec("PRAGMA user_version = \(Self.schemaVersion)")
    }

    private func migrateV2() throws {
        try exec("""
        ALTER TABLE hourly ADD COLUMN battery_minutes INTEGER NOT NULL DEFAULT 0;
        CREATE TABLE IF NOT EXISTS sleep_sessions (
            start INTEGER PRIMARY KEY, end INTEGER NOT NULL, pct_start INTEGER NOT NULL,
            pct_end INTEGER NOT NULL, plugged INTEGER NOT NULL, wake_reason TEXT
        );
        """)
    }

    private func migrateV1() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS samples (
            ts INTEGER PRIMARY KEY, percent INTEGER NOT NULL, charging INTEGER NOT NULL,
            external INTEGER NOT NULL, system_mw INTEGER, battery_mw INTEGER, adapter_mw INTEGER,
            temp_c REAL, brightness REAL, gpu_mw INTEGER, ext_displays INTEGER NOT NULL DEFAULT 0,
            lid_closed INTEGER NOT NULL DEFAULT 0, low_power INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS app_energy (
            ts INTEGER NOT NULL, app TEXT NOT NULL, energy_mj INTEGER NOT NULL,
            cpu_ms INTEGER NOT NULL, wakeups INTEGER NOT NULL, PRIMARY KEY (ts, app)
        ) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS hourly (
            ts INTEGER PRIMARY KEY, avg_percent REAL, min_percent INTEGER, max_percent INTEGER,
            avg_system_mw REAL, discharge_mwh REAL, charging_minutes INTEGER, minutes INTEGER,
            max_temp_c REAL, avg_brightness REAL
        );
        CREATE TABLE IF NOT EXISTS app_hourly (
            ts INTEGER NOT NULL, app TEXT NOT NULL, energy_mj INTEGER NOT NULL,
            cpu_ms INTEGER NOT NULL, wakeups INTEGER NOT NULL, PRIMARY KEY (ts, app)
        ) WITHOUT ROWID;
        """)
    }

    // MARK: - Writes

    public func insert(_ s: PowerSample) throws {
        try run("""
            INSERT OR REPLACE INTO samples (ts, percent, charging, external, system_mw, battery_mw, adapter_mw,
              temp_c, brightness, gpu_mw, ext_displays, lid_closed, low_power)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            [Int(s.time.timeIntervalSince1970), s.percent, s.isCharging, s.externalConnected,
             s.systemWatts.map(Self.mw), s.batteryWatts.map(Self.mw), s.adapterWatts.map(Self.mw),
             s.temperature, s.brightness, s.gpuWatts.map(Self.mw), s.externalDisplays, s.lidClosed, s.lowPowerMode])
    }

    public func insert(_ rows: [AppEnergy]) throws {
        guard !rows.isEmpty else { return }
        try exec("BEGIN")
        do {
            for r in rows {
                try run("""
                    INSERT INTO app_energy (ts, app, energy_mj, cpu_ms, wakeups) VALUES (?,?,?,?,?)
                    ON CONFLICT(ts, app) DO UPDATE SET energy_mj = energy_mj + excluded.energy_mj,
                      cpu_ms = cpu_ms + excluded.cpu_ms, wakeups = wakeups + excluded.wakeups
                    """,
                    [Int(r.time.timeIntervalSince1970), r.app, Int((r.joules * 1000).rounded()),
                     Int((r.cpuSeconds * 1000).rounded()), r.wakeups])
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// Folds minute rows older than `cutoff` into hourly rows and deletes them.
    /// Discharge energy integrates negative battery power over each minute.
    public func rollUp(before cutoff: Date) throws {
        let c = Int(cutoff.timeIntervalSince1970) / 3600 * 3600   // only whole hours
        try exec("BEGIN")
        do {
            try run("""
                INSERT OR REPLACE INTO hourly (ts, avg_percent, min_percent, max_percent, avg_system_mw,
                       discharge_mwh, charging_minutes, minutes, max_temp_c, avg_brightness, battery_minutes)
                SELECT ts / 3600 * 3600, AVG(percent), MIN(percent), MAX(percent), AVG(system_mw),
                       SUM(CASE WHEN battery_mw < 0 AND external = 0 THEN -battery_mw ELSE 0 END) / 60.0,
                       SUM(charging), COUNT(*), MAX(temp_c), AVG(brightness), SUM(1 - external)
                FROM samples WHERE ts < ? GROUP BY ts / 3600
                """, [c])
            try run("""
                INSERT OR REPLACE INTO app_hourly
                SELECT ts / 3600 * 3600, app, SUM(energy_mj), SUM(cpu_ms), SUM(wakeups)
                FROM app_energy WHERE ts < ? GROUP BY ts / 3600, app
                """, [c])
            try run("DELETE FROM samples WHERE ts < ?", [c])
            try run("DELETE FROM app_energy WHERE ts < ?", [c])
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: - Reads

    public func samples(since: Date) throws -> [PowerSample] {
        try query("""
            SELECT ts, percent, charging, external, system_mw, battery_mw, adapter_mw, temp_c, brightness,
                   gpu_mw, ext_displays, lid_closed, low_power
            FROM samples WHERE ts >= ? ORDER BY ts
            """, [Int(since.timeIntervalSince1970)]) { st in
            PowerSample(
                time: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                percent: Int(sqlite3_column_int(st, 1)),
                isCharging: sqlite3_column_int(st, 2) != 0,
                externalConnected: sqlite3_column_int(st, 3) != 0,
                systemWatts: Self.optInt(st, 4).map(Self.watts),
                batteryWatts: Self.optInt(st, 5).map(Self.watts),
                adapterWatts: Self.optInt(st, 6).map(Self.watts),
                temperature: Self.optDouble(st, 7),
                brightness: Self.optDouble(st, 8),
                gpuWatts: Self.optInt(st, 9).map(Self.watts),
                externalDisplays: Int(sqlite3_column_int(st, 10)),
                lidClosed: sqlite3_column_int(st, 11) != 0,
                lowPowerMode: sqlite3_column_int(st, 12) != 0
            )
        }
    }

    /// Apps ranked by energy since `since`, across minute and hourly tables.
    public func topApps(since: Date, limit: Int = 20) throws -> [AppTotal] {
        let t = Int(since.timeIntervalSince1970)
        return try query("""
            SELECT app, SUM(energy_mj), SUM(cpu_ms), SUM(wakeups) FROM (
              SELECT app, energy_mj, cpu_ms, wakeups FROM app_energy WHERE ts >= ?
              UNION ALL
              SELECT app, energy_mj, cpu_ms, wakeups FROM app_hourly WHERE ts >= ?
            ) GROUP BY app ORDER BY SUM(energy_mj) DESC LIMIT ?
            """, [t, t, limit]) { st in
            AppTotal(app: String(cString: sqlite3_column_text(st, 0)),
                     joules: Double(sqlite3_column_int64(st, 1)) / 1000,
                     cpuSeconds: Double(sqlite3_column_int64(st, 2)) / 1000,
                     wakeups: Int(sqlite3_column_int64(st, 3)))
        }
    }

    /// Apps ranked by energy in [from, to).
    public func topApps(from: Date, to: Date, limit: Int = 20) throws -> [AppTotal] {
        let a = Int(from.timeIntervalSince1970), b = Int(to.timeIntervalSince1970)
        return try query("""
            SELECT app, SUM(energy_mj), SUM(cpu_ms), SUM(wakeups) FROM (
              SELECT app, energy_mj, cpu_ms, wakeups FROM app_energy WHERE ts >= ? AND ts < ?
              UNION ALL
              SELECT app, energy_mj, cpu_ms, wakeups FROM app_hourly WHERE ts >= ? AND ts < ?
            ) GROUP BY app ORDER BY SUM(energy_mj) DESC LIMIT ?
            """, [a, b, a, b, limit]) { st in
            AppTotal(app: String(cString: sqlite3_column_text(st, 0)),
                     joules: Double(sqlite3_column_int64(st, 1)) / 1000,
                     cpuSeconds: Double(sqlite3_column_int64(st, 2)) / 1000,
                     wakeups: Int(sqlite3_column_int64(st, 3)))
        }
    }

    /// One app's energy per hour since `since` (minute rows grouped, plus rollups).
    public func appHours(_ app: String, since: Date) throws -> [AppHour] {
        let t = Int(since.timeIntervalSince1970)
        return try query("""
            SELECT h, SUM(e), SUM(c), SUM(w) FROM (
              SELECT ts / 3600 * 3600 AS h, energy_mj AS e, cpu_ms AS c, wakeups AS w FROM app_energy WHERE app = ? AND ts >= ?
              UNION ALL
              SELECT ts, energy_mj, cpu_ms, wakeups FROM app_hourly WHERE app = ? AND ts >= ?
            ) GROUP BY h ORDER BY h
            """, [app, t, app, t]) { st in
            AppHour(start: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                    joules: Double(sqlite3_column_int64(st, 1)) / 1000,
                    cpuSeconds: Double(sqlite3_column_int64(st, 2)) / 1000,
                    wakeups: Int(sqlite3_column_int64(st, 3)))
        }
    }

    /// Average power drawn from the battery while unplugged, in [from, to).
    /// nil when there are fewer than `minMinutes` on battery.
    public func dischargeWatts(from: Date, to: Date, minMinutes: Int = 30) throws -> DischargeStats? {
        let a = Int(from.timeIntervalSince1970), b = Int(to.timeIntervalSince1970)
        let rows = try query("""
            SELECT SUM(mwh), SUM(mins) FROM (
              SELECT SUM(-battery_mw) / 60.0 AS mwh, COUNT(*) AS mins FROM samples
                WHERE ts >= ? AND ts < ? AND external = 0 AND battery_mw < 0
              UNION ALL
              SELECT SUM(discharge_mwh), SUM(battery_minutes) FROM hourly WHERE ts >= ? AND ts < ?
            )
            """, [a, b, a, b]) { st in
            (Self.optDouble(st, 0) ?? 0, Self.optInt(st, 1) ?? 0)
        }
        guard let (mwh, mins) = rows.first, mins >= minMinutes, mins > 0 else { return nil }
        return DischargeStats(watts: mwh / 1000 / (Double(mins) / 60), minutes: mins)
    }

    public func insert(_ s: SleepSession) throws {
        try run("""
            INSERT OR REPLACE INTO sleep_sessions (start, end, pct_start, pct_end, plugged, wake_reason,
              dark_wakes, dark_secs, wake_cause, wake_by)
            VALUES (?,?,?,?,?,?,?,?,?,?)
            """, [Int(s.start.timeIntervalSince1970), Int(s.end.timeIntervalSince1970),
                  s.percentStart, s.percentEnd, s.pluggedIn, s.wakeReason, s.darkWakes, s.darkSeconds, s.wakeCause, s.wakeScheduler])
    }

    public func sleepSessions(since: Date) throws -> [SleepSession] {
        try query("""
            SELECT start, end, pct_start, pct_end, plugged, wake_reason, dark_wakes, dark_secs, wake_cause, wake_by FROM sleep_sessions
            WHERE end >= ? ORDER BY start
            """, [Int(since.timeIntervalSince1970)]) { st in
            SleepSession(start: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                         end: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 1))),
                         percentStart: Int(sqlite3_column_int(st, 2)),
                         percentEnd: Int(sqlite3_column_int(st, 3)),
                         pluggedIn: sqlite3_column_int(st, 4) != 0,
                         wakeReason: sqlite3_column_type(st, 5) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(st, 5)),
                         darkWakes: Int(sqlite3_column_int(st, 6)),
                         darkSeconds: Int(sqlite3_column_int(st, 7)),
                         wakeCause: sqlite3_column_type(st, 8) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(st, 8)),
                         wakeScheduler: sqlite3_column_type(st, 9) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(st, 9)))
        }
    }

    /// Per-hour summaries (hourly rollups + not-yet-rolled minute rows) since `since`.
    public func hourSummaries(since: Date) throws -> [HourSummary] {
        let t = Int(since.timeIntervalSince1970)
        return try query("""
            SELECT ts, minutes, battery_minutes, discharge_mwh FROM hourly WHERE ts >= ?
            UNION ALL
            SELECT ts / 3600 * 3600, COUNT(*), SUM(1 - external),
                   SUM(CASE WHEN battery_mw < 0 AND external = 0 THEN -battery_mw ELSE 0 END) / 60.0
            FROM samples WHERE ts >= ? GROUP BY ts / 3600
            ORDER BY 1
            """, [t, t]) { st in
            HourSummary(start: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                        minutes: Int(sqlite3_column_int(st, 1)),
                        batteryMinutes: Int(sqlite3_column_int(st, 2)),
                        dischargeWh: (Self.optDouble(st, 3) ?? 0) / 1000)
        }
    }

    /// Per-hour detail for pattern analysis: rolled-up hours plus the recent raw minutes.
    public func hourDetails(since: Date) throws -> [HourDetail] {
        let t = Int(since.timeIntervalSince1970)
        return try query("""
            SELECT ts, minutes, battery_minutes, charging_minutes, avg_percent, min_percent, max_percent,
                   discharge_mwh, avg_brightness, COALESCE(avg_system_mw, 0) * minutes / 60.0 FROM hourly WHERE ts >= ?
            UNION ALL
            SELECT ts / 3600 * 3600, COUNT(*), SUM(1 - external), SUM(charging), AVG(percent), MIN(percent), MAX(percent),
                   SUM(CASE WHEN battery_mw < 0 AND external = 0 THEN -battery_mw ELSE 0 END) / 60.0, AVG(brightness),
                   SUM(COALESCE(system_mw, 0)) / 60.0
            FROM samples WHERE ts >= ? GROUP BY ts / 3600
            ORDER BY 1
            """, [t, t]) { st in
            HourDetail(start: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                       minutes: Int(sqlite3_column_int(st, 1)),
                       batteryMinutes: Int(sqlite3_column_int(st, 2)),
                       chargingMinutes: Int(sqlite3_column_int(st, 3)),
                       avgPercent: Self.optDouble(st, 4) ?? 0,
                       minPercent: Int(sqlite3_column_int(st, 5)),
                       maxPercent: Int(sqlite3_column_int(st, 6)),
                       dischargeWh: (Self.optDouble(st, 7) ?? 0) / 1000,
                       brightness: Self.optDouble(st, 8),
                       systemWh: (Self.optDouble(st, 9) ?? 0) / 1000)
        }
    }

    // MARK: - Focus time, unplugs, chargers

    /// Seconds an app was frontmost, added to its hour.
    public func addFocus(app: String, seconds: Int, at time: Date) throws {
        guard seconds > 0 else { return }
        try run("""
            INSERT INTO app_focus (ts, app, seconds) VALUES (?,?,?)
            ON CONFLICT(ts, app) DO UPDATE SET seconds = seconds + excluded.seconds
            """, [Int(time.timeIntervalSince1970) / 3600 * 3600, app, seconds])
    }

    /// Frontmost seconds per app in [from, to).
    public func focusSeconds(from: Date, to: Date) throws -> [String: Int] {
        let rows = try query("SELECT app, SUM(seconds) FROM app_focus WHERE ts >= ? AND ts < ? GROUP BY app",
                             [Int(from.timeIntervalSince1970) / 3600 * 3600, Int(to.timeIntervalSince1970)]) { st in
            (String(cString: sqlite3_column_text(st, 0)), Int(sqlite3_column_int64(st, 1)))
        }
        return Dictionary(rows, uniquingKeysWith: +)
    }

    public func recordUnplug(at time: Date, percent: Int) throws {
        try run("INSERT OR REPLACE INTO unplugs (ts, percent) VALUES (?,?)", [Int(time.timeIntervalSince1970), percent])
    }

    public func unplugs(since: Date) throws -> [Date] {
        try query("SELECT ts FROM unplugs WHERE ts >= ? ORDER BY ts", [Int(since.timeIntervalSince1970)]) { st in
            Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0)))
        }
    }

    /// Notes a charger: a new session when `newSession`, and its highest draw seen.
    public func recordCharger(_ c: ChargerRecord, newSession: Bool, at time: Date) throws {
        try run("""
            INSERT INTO chargers (key, name, watts, first_seen, last_seen, peak_mw, sessions, wireless)
            VALUES (?,?,?,?,?,?,1,?)
            ON CONFLICT(key) DO UPDATE SET last_seen = excluded.last_seen,
              peak_mw = MAX(peak_mw, excluded.peak_mw), sessions = sessions + ?
            """, [c.key, c.name, c.watts, Int(time.timeIntervalSince1970), Int(time.timeIntervalSince1970),
                  Int((c.peakWatts * 1000).rounded()), c.wireless, newSession ? 1 : 0])
    }

    public func chargers() throws -> [ChargerRecord] {
        try query("SELECT key, name, watts, first_seen, last_seen, peak_mw, sessions, wireless FROM chargers ORDER BY last_seen DESC", []) { st in
            ChargerRecord(name: String(cString: sqlite3_column_text(st, 1)), watts: Int(sqlite3_column_int(st, 2)),
                          wireless: sqlite3_column_int(st, 7) != 0,
                          firstSeen: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 3))),
                          lastSeen: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 4))),
                          peakWatts: Double(sqlite3_column_int64(st, 5)) / 1000,
                          sessions: Int(sqlite3_column_int(st, 6)))
        }
    }

    /// One health reading per day (latest wins).
    public func recordHealth(_ p: HealthPoint) throws {
        let day = Int(Calendar.current.startOfDay(for: p.day).timeIntervalSince1970)
        try run("INSERT OR REPLACE INTO health_daily (day, health, cycles) VALUES (?,?,?)", [day, p.health, p.cycles])
    }

    public func healthHistory() throws -> [HealthPoint] {
        try query("SELECT day, health, cycles FROM health_daily ORDER BY day", []) { st in
            HealthPoint(day: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                        health: sqlite3_column_double(st, 1), cycles: Int(sqlite3_column_int(st, 2)))
        }
    }

    /// Oldest data point in either table.
    public func earliestTime() throws -> Date? {
        let t = try scalarInt("SELECT MIN(t) FROM (SELECT MIN(ts) AS t FROM samples UNION ALL SELECT MIN(ts) FROM hourly)")
        return t.map { Date(timeIntervalSince1970: Double($0)) }
    }

    public func hourlyCount() throws -> Int { try scalarInt("SELECT COUNT(*) FROM hourly") ?? 0 }

    // MARK: - SQLite plumbing

    private static func mw(_ w: Double) -> Int { Int((w * 1000).rounded()) }
    private static func watts(_ mw: Int) -> Double { Double(mw) / 1000 }

    private static func optInt(_ st: OpaquePointer, _ i: Int32) -> Int? {
        sqlite3_column_type(st, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, i))
    }
    private static func optDouble(_ st: OpaquePointer, _ i: Int32) -> Double? {
        sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_double(st, i)
    }

    private func error() -> HistoryStoreError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func prepare(_ sql: String, _ params: [Any?]) throws -> OpaquePointer {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw error() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case nil: sqlite3_bind_null(st, idx)
            case let v as Bool: sqlite3_bind_int(st, idx, v ? 1 : 0)
            case let v as Int: sqlite3_bind_int64(st, idx, Int64(v))
            case let v as Double: sqlite3_bind_double(st, idx, v)
            case let v as String: sqlite3_bind_text(st, idx, v, -1, transient)
            default: sqlite3_finalize(st); throw HistoryStoreError.sqlite("unsupported bind type \(type(of: p!))")
            }
        }
        return st
    }

    private func run(_ sql: String, _ params: [Any?]) throws {
        let st = try prepare(sql, params)
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_DONE else { throw error() }
    }

    private func query<T>(_ sql: String, _ params: [Any?], row: (OpaquePointer) -> T) throws -> [T] {
        let st = try prepare(sql, params)
        defer { sqlite3_finalize(st) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_ROW { out.append(row(st)) }
            else if rc == SQLITE_DONE { return out }
            else { throw error() }
        }
    }

    private func scalarInt(_ sql: String) throws -> Int? {
        try query(sql, []) { sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : Int(sqlite3_column_int64($0, 0)) }.first ?? nil
    }
}
