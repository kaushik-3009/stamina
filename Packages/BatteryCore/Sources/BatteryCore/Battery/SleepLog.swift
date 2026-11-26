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
    }

    /// Parses log text, keeping dark wakes inside [start, end].
    public static func summarize(_ log: String, from start: Date, to end: Date) -> Summary {
        var count = 0, secs = 0
        var causes: [String: Int] = [:]
        log.enumerateLines { line, _ in
            guard line.contains("DarkWake from"), line.count > 25,
                  let t = stamp.date(from: String(line.prefix(25))), t >= start, t <= end else { return }
            count += 1
            secs += seconds(line)
            causes[cause(line), default: 0] += 1
        }
        let main = causes.max { $0.value < $1.value }?.key
        return Summary(darkWakes: count, seconds: secs, mainCause: main, causes: causes)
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
