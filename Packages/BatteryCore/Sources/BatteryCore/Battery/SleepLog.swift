import Foundation

/// Reads the system sleep log (`pmset -g log`) to count the background
/// ("dark") wakes during a sleep and name what caused most of them.
public enum SleepLog {
    public struct Summary: Sendable, Equatable {
        public var darkWakes: Int
        public var seconds: Int
        /// Plain cause of most wakes, e.g. "Bluetooth or Wi-Fi".
        public var mainCause: String?
        public var causes: [String: Int]
        /// What scheduled most wakes, e.g. "Apple Intelligence updates", and how many times.
        public var scheduler: String? = nil
        public var schedulerCount: Int = 0
    }

    /// Parses log text, keeping dark wakes inside [start, end].
    public static func summarize(_ log: String, from start: Date, to end: Date) -> Summary {
        var count = 0, secs = 0
        var causes: [String: Int] = [:]
        var schedulers: [String: Int] = [:]
        log.enumerateLines { line, _ in
            let isWake = line.contains("DarkWake from"), isRequest = line.contains("Wake Requests")
            guard isWake || isRequest, line.count > 25,
                  let t = stamp.date(from: String(line.prefix(25))), t >= start, t <= end else { return }
            if isRequest {
                if let who = scheduler(line) { schedulers[who, default: 0] += 1 }
                return
            }
            count += 1
            secs += seconds(line)
            causes[cause(line), default: 0] += 1
        }
        let main = causes.max { $0.value < $1.value }?.key
        var s = Summary(darkWakes: count, seconds: secs, mainCause: main, causes: causes)
        if let top = schedulers.max(by: { $0.value < $1.value }) {
            s.scheduler = top.key; s.schedulerCount = top.value
        }
        return s
    }

    /// Runs `pmset -g log` (a few MB) and summarizes. Call off the main thread.
    public static func read(from start: Date, to end: Date) -> Summary? {
        readText().map { summarize($0, from: start, to: end) }
    }

    /// The raw log text.
    public static func readText() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "log"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    static func cause(_ line: String) -> String {
        let l = line.lowercased()
        let due = l.range(of: "due to ").map { String(l[$0.upperBound...]) } ?? l
        if due.contains("wifibt") || due.contains("bluetooth") { return "Bluetooth or Wi-Fi" }
        if due.contains("tcpkeepalive") || due.contains("network") || due.contains("arpt") || due.contains("wlan") {
            return "network activity"
        }
        if due.contains("rtc") || due.contains("maintenance") || due.contains("sleepservice") { return "scheduled system tasks" }
        if due.contains("acattach") || due.contains("ac attach") || due.contains("usb-c") || due.contains("power") {
            return "the charger"
        }
        return "other hardware"
    }

    /// The starred (next due) entry of a "Wake Requests" line, in plain words.
    static func scheduler(_ line: String) -> String? {
        guard let star = line.range(of: "[*process=") else { return nil }
        let entry = line[star.upperBound...].prefix { $0 != "]" }
        let process = String(entry.prefix { $0 != " " })
        let info = entry.range(of: "info=\"").map { String(entry[$0.upperBound...].prefix { $0 != "\"" }) } ?? ""
        return friendlyScheduler(process: process, info: info)
    }

    static func friendlyScheduler(process: String, info: String) -> String {
        let i = info.lowercased()
        let known: [(String, String)] = [
            ("intelligence", "Apple Intelligence updates"), ("calaccessd", "Calendar"), ("softwareupdate", "Software Update"),
            ("backupd", "Time Machine"), ("photoanalysis", "Photos analysis"), ("mediaanalysis", "Photos analysis"),
            ("findmy", "Find My"), ("icloud", "iCloud"), ("cloudd", "iCloud"), ("apsd", "push notifications"),
            ("spotlight", "Spotlight"), ("mds", "Spotlight"),
        ]
        if let hit = known.first(where: { i.contains($0.0) }) { return hit.1 }
        switch process {
        case "mDNSResponder": return "network upkeep (mDNSResponder)"
        case "dasd": return "macOS background tasks"
        case "powerd":
            // "com.apple.alarm.user-invisible-com.apple.acmd.alarm" → acmd
            if let r = i.range(of: "com.apple.alarm.user-invisible-com.apple.") {
                let name = i[r.upperBound...].prefix { $0 != "." && $0 != "," }
                if !name.isEmpty { return "a system alarm (\(name))" }
            }
            return "a scheduled system alarm"
        default: return process
        }
    }

    static func seconds(_ line: String) -> Int {
        let parts = line.split(separator: " ")
        guard let i = parts.lastIndex(of: "secs"), i > 0 else { return 0 }
        return Int(parts[i - 1]) ?? 0
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f
    }()
}
