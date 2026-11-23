import Foundation

/// Plain CSV for people who want to dig into their own history.
public enum CSVExport {
    static func cell(_ v: Double?, _ digits: Int = 2) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "" }
    static func time(_ d: Date) -> String { d.ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted)) }
    static func quote(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// One row per minute (the last ~2 days are kept at this resolution).
    public static func samples(_ rows: [PowerSample]) -> String {
        var out = "time,percent,charging,plugged_in,mac_watts,battery_watts,charger_watts,temperature_c,brightness,gpu_watts,low_power_mode\n"
        for s in rows {
            out += [time(s.time), "\(s.percent)", s.isCharging ? "1" : "0", s.externalConnected ? "1" : "0",
                    cell(s.systemWatts), cell(s.batteryWatts), cell(s.adapterWatts), cell(s.temperature, 1),
                    cell(s.brightness), cell(s.gpuWatts), s.lowPowerMode ? "1" : "0"].joined(separator: ",") + "\n"
        }
        return out
    }

    /// One row per hour, all history.
    public static func hours(_ rows: [HourDetail]) -> String {
        var out = "hour,minutes_recorded,minutes_on_battery,minutes_charging,avg_percent,min_percent,max_percent,battery_used_wh,avg_brightness\n"
        for h in rows {
            out += [time(h.start), "\(h.minutes)", "\(h.batteryMinutes)", "\(h.chargingMinutes)", cell(h.avgPercent, 1),
                    "\(h.minPercent)", "\(h.maxPercent)", cell(h.dischargeWh, 3), cell(h.brightness)].joined(separator: ",") + "\n"
        }
        return out
    }

    /// Energy per app over a period.
    public static func apps(_ rows: [AppTotal]) -> String {
        var out = "app,energy_wh,cpu_seconds,wakeups\n"
        for a in rows {
            out += [quote(a.app), cell(a.joules / 3600, 3), cell(a.cpuSeconds, 0), "\(a.wakeups)"].joined(separator: ",") + "\n"
        }
        return out
    }
}
