import BatteryCore
import ChargeControl
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Owns the SMC and enforces the config. Everything runs on the main queue.
@MainActor
final class Controller {
    private let smc: SMC
    private let battery = BatteryReader()
    private(set) var config: ChargeConfig
    private var adapterCut = false
    private var reason = "Starting"
    private var lastPercent: Int?
    private var pluggedIn = false
    private var lastError: String?
    private var timer: Timer?
    /// Our own CHIE writes make macOS briefly report "unplugged". Ignore plug
    /// state for a few seconds after each switch.
    private var lastSwitch = Date.distantPast
    private var switchTimes: [Date] = []
    private var pausedUntil: Date?
    private var heatPaused = false
    static let settleTime: TimeInterval = 5
    static let maxSwitches = 3            // per flapWindow
    static let flapWindow: TimeInterval = 120
    static let flapPause: TimeInterval = 600

    static let chieOn: UInt8 = 0x00
    static let chieCut: UInt8 = 0x08
    static let aclcSystem: UInt8 = 0x00
    static let aclcOff: UInt8 = 0x01

    init() throws {
        smc = try SMC()
        config = Self.loadConfig()
        // Whatever a previous run left behind, start from a known state.
        if let v = smc.readIfPresent("CHIE")?.bytes.first, v != Self.chieOn {
            adapterCut = true
        }
    }

    // MARK: Config

    static func loadConfig() -> ChargeConfig {
        let legacy = ["Joulie", "BatteryToolkit"].map { URL(fileURLWithPath: "/Library/Application Support/\($0)/helper-config.json") }
        guard let data = ([HelperConstants.configURL] + legacy).lazy.compactMap({ try? Data(contentsOf: $0) }).first,
              let c = try? JSONDecoder().decode(ChargeConfig.self, from: data) else { return .default }
        return c.sanitized
    }

    private func saveConfig() {
        let url = HelperConstants.configURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(config) { try? data.write(to: url, options: .atomic) }
    }

    func apply(_ new: ChargeConfig) {
        config = new.sanitized
        saveConfig()
        log("config: limit \(config.limit)% sail \(config.sailRange) discharge \(config.dischargeTo.map(String.init) ?? "-") led \(config.led.rawValue)")
        evaluate()
    }

    var status: HelperStatus {
        HelperStatus(version: HelperConstants.version, config: config, adapterCut: adapterCut, reason: reason,
                     percent: lastPercent, pluggedIn: pluggedIn, lastError: lastError)
    }

    // MARK: Loop

    func evaluate() {
        guard let snap = try? battery.snapshot() else {
            setAdapter(cut: false)
            reason = "Battery unreadable, charging normally"
            schedule(after: 60)
            return
        }
        lastPercent = snap.percent

        // Settling after our own switch: keep the current state, look again shortly.
        if Date().timeIntervalSince(lastSwitch) < Self.settleTime {
            schedule(after: Self.settleTime)
            return
        }
        // While we hold the adapter off, macOS says "unplugged"; trust the
        // charger's own presence signals instead.
        pluggedIn = snap.externalConnected || (adapterCut && Self.adapterPresent(snap: snap, smc: smc))

        if let until = pausedUntil, Date() < until {
            setAdapter(cut: false)
            reason = "Paused because the charger kept switching. Limit resumes at \(until.formatted(date: .omitted, time: .shortened))"
            schedule(after: until.timeIntervalSinceNow + 1)
            return
        }
        pausedUntil = nil

        let d = ChargePolicy.decide(config: config, .init(
            percent: snap.percent, pluggedIn: pluggedIn, adapterCut: adapterCut,
            nativeLimit: NativeChargeLimit.current()?.limit, temperature: smc.batteryTemperature(),
            heatPaused: heatPaused))
        heatPaused = d.heatPaused
        if d.dischargeDone {
            config.dischargeTo = nil
            saveConfig()
        }
        if let change = d.calibrationChange {
            config.calibration = change
            saveConfig()
            log("calibration: \(change?.phase.rawValue ?? "done")")
        }
        setAdapter(cut: d.cutAdapter)
        reason = d.reason
        applyLED()
        applyLowPower(config.lowPowerWanted(percent: snap.percent, pluggedIn: pluggedIn))
        schedule(after: ChargePolicy.nextCheck(percent: snap.percent, config: config))
    }

    private func schedule(after seconds: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { [weak self] in self?.evaluate() }
        }
        t.tolerance = seconds * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func setAdapter(cut: Bool) {
        let want = cut ? Self.chieCut : Self.chieOn
        let current = smc.readIfPresent("CHIE")?.bytes.first
        guard current != want || cut != adapterCut else { return }
        do {
            try smc.write("CHIE", bytes: [want])
            if cut != adapterCut {
                log(cut ? "adapter OFF" : "adapter ON")
                lastSwitch = Date()
                switchTimes = switchTimes.filter { Date().timeIntervalSince($0) < Self.flapWindow } + [Date()]
                if switchTimes.count > Self.maxSwitches && cut {
                    // Safety net: something keeps undoing us. Stop and charge normally.
                    try? smc.write("CHIE", bytes: [Self.chieOn])
                    adapterCut = false
                    pausedUntil = Date().addingTimeInterval(Self.flapPause)
                    lastError = "Charger switched \(switchTimes.count)× in 2 min. Limit paused for 10 min"
                    log(lastError!)
                    switchTimes = []
                    return
                }
            }
            adapterCut = cut
            lastError = nil
        } catch {
            lastError = "CHIE write failed: \(error)"
            log(lastError!)
        }
    }

    private func applyLED() {
        // System mode: write once when switching back, then leave the LED alone.
        let want = config.led == .off ? Self.aclcOff : Self.aclcSystem
        if config.led == .system && lastLED == Self.aclcSystem { return }
        if config.led == .off && lastLED == want && !adapterChangedSinceLED { return }
        do {
            try smc.write("ACLC", bytes: [want])
            lastLED = want
            adapterChangedSinceLED = false
        } catch {
            lastError = "ACLC write failed: \(error)"
        }
    }
    /// Only acts when the wanted state changes, so a manual toggle by the user sticks.
    private func applyLowPower(_ wanted: Bool?) {
        guard let wanted else { lastLowPower = nil; return }
        guard wanted != lastLowPower else { return }
        lastLowPower = wanted
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-a", "lowpowermode", wanted ? "1" : "0"]
        do {
            try p.run(); p.waitUntilExit()
            log("low power mode \(wanted ? "on" : "off")")
        } catch {
            lastError = "pmset failed: \(error)"
        }
    }
    private var lastLowPower: Bool?

    private var lastLED: UInt8?
    private var adapterChangedSinceLED = false

    /// Power source changed (plug / unplug): re-check now, and re-assert the LED
    /// because macOS resets it on plug events.
    func powerSourceChanged() {
        adapterChangedSinceLED = true
        // Changes we caused ourselves are handled by the settle timer.
        if Date().timeIntervalSince(lastSwitch) < Self.settleTime { return }
        evaluate()
    }

    /// Is a charger physically attached even though CHIE has it switched off?
    /// SMC AC-W reads 0xFF the moment the cable is pulled and a small port
    /// number while one is attached, even with CHIE cutting power (measured on
    /// an M2 with MagSafe, 2026-11-22). The USB-PD adapter details lag by a
    /// second or so, so they are only the fallback when AC-W is unreadable.
    static func adapterPresent(snap: BatterySnapshot, smc: SMC) -> Bool {
        if let acw = smc.readIfPresent("AC-W")?.bytes.first {
            return acw != 0xFF
        }
        if let w = snap.adapter?.watts, w > 0 { return true }
        return false
    }

    // MARK: Sleep / shutdown

    /// While asleep the helper can't react, so only stay on battery if there is
    /// plenty of headroom; otherwise let the Mac charge normally while asleep.
    func willSleep() {
        if adapterCut, (lastPercent ?? 0) < 30 {
            setAdapter(cut: false)
            log("sleep: battery low, adapter ON for sleep")
        }
    }

    func didWake() {
        evaluate()
    }

    /// Fail-safe: the helper is going away — leave the Mac charging normally.
    func restoreDefaults() {
        try? smc.write("CHIE", bytes: [Self.chieOn])
        try? smc.write("ACLC", bytes: [Self.aclcSystem])
        adapterCut = false
        log("restored CHIE=00 ACLC=00")
    }
}

func log(_ msg: String) {
    FileHandle.standardError.write(Data("[\(Date().formatted(.iso8601))] \(msg)\n".utf8))
}
