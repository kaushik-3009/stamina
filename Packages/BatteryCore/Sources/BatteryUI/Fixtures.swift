import BatteryCore
import ChargeControl
import Foundation

/// Sample states for snapshot previews and tests.
extension DashboardState {
    func with(_ f: (inout DashboardState) -> Void) -> DashboardState { var c = self; f(&c); return c }
}

public enum Fixtures {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)

    /// Two weeks of plausible history: weekday work hours on battery, evenings plugged in.
    public static var report: BatteryReport? {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now).addingTimeInterval(-14 * 86_400)
        var hours: [HourDetail] = []
        for i in 0..<(14 * 24) {
            let t = start.addingTimeInterval(Double(i) * 3600)
            let hod = cal.component(.hour, from: t)
            let wd = cal.component(.weekday, from: t)
            let weekday = (2...6).contains(wd)
            let battery = weekday ? (9..<17).contains(hod) : (11..<14).contains(hod)
            let jitter = Double((i * 7919) % 13) / 10
            let watts = battery ? ((14..<16).contains(hod) && weekday ? 13 + jitter : 5 + jitter) : 0
            hours.append(HourDetail(start: t, minutes: 60, batteryMinutes: battery ? 60 : 0,
                                    chargingMinutes: !battery && (17...19).contains(hod) ? 60 : 0,
                                    avgPercent: battery ? 60 : (hod >= 20 || hod < 9 ? 100 : 80),
                                    minPercent: battery && hod == 16 && i % 3 == 0 ? 16 : 40, maxPercent: 100,
                                    dischargeWh: watts, brightness: battery ? 0.82 : nil))
        }
        let apps = [("Google Chrome", 90_000.0), ("Xcode", 70_000), ("Claude", 30_000), ("Slack", 18_000), ("Spotify", 9_000)]
            .map { AppTotal(app: $0.0, joules: $0.1, cpuSeconds: 0, wakeups: 0) }
        let health = (0..<14).map { HealthPoint(day: start.addingTimeInterval(Double($0) * 86_400),
                                                health: 0.945 - Double($0) * 0.0004, cycles: 200 + $0) }
        return ReportBuilder.build(hours: hours, apps: apps, health: health, fullWh: 50.7, now: now)
    }

    static func battery(percent: Int, charging: Bool, plugged: Bool, amps: Int, tte: Int? = nil, ttf: Int? = nil) -> BatterySnapshot {
        BatterySnapshot(
            timestamp: now, percent: percent, isCharging: charging, isFullyCharged: false,
            externalConnected: plugged, notChargingReason: nil, slowChargingReason: nil,
            designCapacity: 4382, fullChargeCapacity: 4011, nominalChargeCapacity: 4105,
            remainingCapacity: 4011 * percent / 100, cycleCount: 212, designCycleCount: 1000,
            voltage: 12_650, amperage: amps, temperature: 31.4, timeToEmpty: tte, timeToFull: ttf,
            adapter: plugged ? AdapterInfo(watts: 70, voltage: 20_000, current: 3_500, description: "pd charger",
                                           isWireless: false, profiles: []) : nil,
            systemPowerIn: plugged ? 9_400 : 0, systemLoad: 7_900, batteryPower: nil
        )
    }

    static func history(endingAt pct: Int) -> [DashboardState.HistoryPoint] {
        (0..<96).map { i in
            let t = now.addingTimeInterval(Double(i - 96) * 900)
            let phase = Double(i) / 96
            let p = phase < 0.35 ? 95 - Int(phase * 150) : phase < 0.5 ? 43 + Int((phase - 0.35) * 250) : 80 - Int((phase - 0.5) * 70)
            return .init(time: t, percent: i == 95 ? pct : min(100, max(5, p)), charging: phase >= 0.35 && phase < 0.5, systemWatts: 6)
        }
    }

    static let apps: [DashboardState.AppRow] = [
        .init(name: "Google Chrome", bundlePath: "/Applications/Google Chrome.app", watts: 2.41, cpuPercent: 18, gpuWatts: 0.9),
        .init(name: "Claude", bundlePath: "/Applications/Claude.app", watts: 1.12, cpuPercent: 9, gpuWatts: 0.35),
        .init(name: "Zed", bundlePath: "/Applications/Zed.app", watts: 0.48, cpuPercent: 3, gpuWatts: 0.12),
        .init(name: "WindowServer", watts: 0.31, cpuPercent: 4),
        .init(name: "Spotify", bundlePath: "/Applications/Spotify.app", watts: 0.12, cpuPercent: 1),
    ]

    /// The on-battery state with what only the full window shows.
    public static let devices: [DeviceBattery] = [
        DeviceBattery(name: "Magic Mouse", kind: .mouse, percent: 64),
        DeviceBattery(name: "Magic Keyboard", kind: .keyboard, percent: 12),
        DeviceBattery(name: "AirPods Pro", kind: .headphones, percent: 85,
                      parts: [.init(label: "Left", percent: 90), .init(label: "Right", percent: 85), .init(label: "Case", percent: 40)]),
    ]

    /// The plugged-in window (Battery pane: charger check, accessories).
    public static var windowCharging: DashboardState {
        var s = all.first { $0.0 == "charging" }?.1 ?? all[0].1
        s.devices = devices
        s.chargerCheck = ChargerCheck.evaluate(adapter: s.battery?.adapter, systemWatts: 9, peakAdapterWatts: 52)
        s.report = report
        return s
    }

    public static var appDetail: AppDetail {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var hours: [AppHour] = []
        for d in 0..<7 {
            for h in [9, 10, 11, 14, 15, 16, 21] {
                let start = today.addingTimeInterval(Double(-d * 86_400 + h * 3600))
                let base = h >= 14 && h <= 16 ? 2.4 : 1.0
                hours.append(AppHour(start: start, joules: base * (1 + Double((d * 7 + h) % 5) * 0.2) * 3600 * 0.6,
                                     cpuSeconds: 900, wakeups: 400))
            }
        }
        let ctx = hours.map { HourDetail(start: $0.start, minutes: 60, batteryMinutes: $0.start.timeIntervalSince(today) > -3 * 86_400 ? 40 : 10,
                                         chargingMinutes: 0, avgPercent: 60, minPercent: 50, maxPercent: 70, dischargeWh: 5, brightness: 0.6) }
        return AppDetail.build(name: "Google Chrome", hours: hours, context: ctx, allAppsJoules: 3600 * 260)
    }

    public static var window: DashboardState {
        var s = all[0].1
        s.weekApps = apps.map { var a = $0; a.watts *= 0.7; a.energyWh = a.watts * 7 * 9; return a }
        s.dayApps = s.dayApps.map { var a = $0; a.energyWh = a.watts * 24; return a }
        s.report = report
        s.devices = devices
        return s
    }

    public static let all: [(String, DashboardState)] = [
        ("on-battery", DashboardState(
            battery: battery(percent: 62, charging: false, plugged: false, amps: -640, tte: 287),
            systemWatts: 8.1, adapterWatts: nil, chargeLimit: NativeChargeLimit(limit: 80, reason: "manualChargeLimit"),
            liveApps: apps, dayApps: apps.reversed().map { var a = $0; a.watts *= 0.6; return a }.sorted { $0.watts > $1.watts },
            keepingAwake: [PowerAssertion(pid: 1, processName: "Claude", type: "NoDisplaySleepAssertion", name: "Video Wake Lock")],
            history: history(endingAt: 62),
            insights: [
                Insight(id: "runaway", severity: .warning, icon: "flame", title: "Google Chrome is using a lot of power",
                        detail: "Averaging 3.4 W over the last 10 minutes, 42% of your Mac's power. Quitting it would add about 1.2 h.",
                        action: .quitApp("Google Chrome")),
                Insight(id: "brightness", severity: .tip, icon: "sun.max", title: "Brightness is at 90%",
                        detail: "Dropping to 50% saves about 2.5 W ≈ 45 min more battery."),
                Insight(id: "keyboard-light", severity: .tip, icon: "light.max", title: "Keyboard light is at 80%",
                        detail: "It uses about 0.4 W. Turning it off adds about 18 min.", action: .keyboardLightOff),
            ],
            breakdown: PowerBreakdown(total: 8.1, display: 4.2, apps: 2.6, system: 1.3)).with {
                $0.planLabel = "Trial · 12d"
                $0.todayDiff = TodayDiff(todayWatts: 8.1, usualWatts: 6.0, headline: "Draining 35% faster than usual", lines: [
                    .init(id: "new-Zoom", icon: "sparkle", title: "Zoom is new today",
                          detail: "Averaging 1.6 W. It barely ran in the past week.", direction: .new, watts: 1.6),
                    .init(id: "brightness", icon: "sun.max.fill", title: "Screen brighter than usual",
                          detail: "90% on average vs 60%, about 2.0 W more.", direction: .more, watts: 2.0),
                    .init(id: "quiet-Xcode", icon: "arrow.down.right", title: "Xcode is quieter than usual",
                          detail: "0.1 W today vs 1.2 W usually.", direction: .less, watts: -1.1),
                ])
                $0.timeLeft = TimeEstimate(minutes: 287, low: 230, high: 340, basis: "last 15 min + your usual")
                $0.advice = ChargingAdvice(title: "Charge to 95% before then",
                                           detail: "Your usual 6 h unplugged from 9 AM takes about 78% (+10% spare).",
                                           suggestedLimit: 95, neededPercent: 88)
                $0.helper = HelperStatus(version: "0.1.0", config: ChargeConfig(limit: 80, sailRange: 5, dischargeTo: nil, led: .system),
                                         adapterCut: false, reason: "Charging to 80%", percent: 62, pluggedIn: false, lastError: nil)
                $0.healthForecast = HealthForecast(health: 0.94, cyclesTo80: 650, date80: Date(timeIntervalSince1970: 1_870_000_000),
                                                   lossPerMonth: 0.004, basis: "42 days of history")
            }),
        ("charging", DashboardState(
            battery: battery(percent: 47, charging: true, plugged: true, amps: 2100, ttf: 38),
            systemWatts: 9.6, adapterWatts: 36.2, chargeLimit: NativeChargeLimit(limit: 80, reason: "manualChargeLimit"),
            liveApps: Array(apps.prefix(3)), history: history(endingAt: 47))),
        ("held-at-limit", DashboardState(
            battery: battery(percent: 80, charging: false, plugged: true, amps: 0),
            systemWatts: 7.4, adapterWatts: 7.2, chargeLimit: NativeChargeLimit(limit: 80, reason: "manualChargeLimit"),
            history: history(endingAt: 80))),
        ("sailing", DashboardState(
            battery: battery(percent: 63, charging: false, plugged: true, amps: -560),
            systemWatts: 7.1, adapterWatts: 0.2, chargeLimit: NativeChargeLimit(limit: 80, reason: "manualChargeLimit"),
            liveApps: Array(apps.prefix(3)), history: history(endingAt: 63),
            helper: HelperStatus(version: "0.1.0", config: ChargeConfig(limit: 65, sailRange: 5, dischargeTo: nil, led: .system),
                                 adapterCut: true, reason: "Resting on the charger. Charging resumes at 60%", percent: 63,
                                 pluggedIn: true, lastError: nil))),
        ("free", DashboardState(
            battery: battery(percent: 62, charging: false, plugged: false, amps: -640, tte: 287),
            systemWatts: 8.1, liveApps: apps, history: history(endingAt: 62),
            insights: [Insight(id: "x", severity: .tip, icon: "sun.max", title: "x", detail: "x"),
                       Insight(id: "y", severity: .tip, icon: "sun.max", title: "y", detail: "y")],
            breakdown: PowerBreakdown(total: 8.1, display: 4.2, apps: 2.6, system: 1.3)).with {
                $0.isPro = false; $0.planLabel = "Free"
            }),
        ("first-launch", DashboardState(
            battery: battery(percent: 100, charging: false, plugged: true, amps: 0),
            systemWatts: 5.2, adapterWatts: 5.4)),
        ("low-battery", DashboardState(
            battery: battery(percent: 9, charging: false, plugged: false, amps: -1400, tte: 21),
            systemWatts: 17.8, liveApps: apps, history: history(endingAt: 9))),
    ]
}
