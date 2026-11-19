// btdiag — developer diagnostics for BatteryCore.
//
//   btdiag battery            one-shot battery / charger / power report
//   btdiag watch [secs]       live power readout (default every 1 s, Ctrl-C to stop)
//   btdiag smc probe          which charge-control / LED / temperature keys exist
//   btdiag smc read KEY...    read raw SMC keys
//   btdiag smc list [PREFIX]  enumerate SMC keys (optionally filtered by prefix)
//   btdiag json               battery snapshot as JSON

import BatteryCore
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func usage() -> Never {
    print("""
    usage: btdiag <command>
      battery              battery, charger and power report
      watch [seconds]      live power readout
      json                 snapshot as JSON
      smc probe            probe charge-control, LED and temperature keys
      smc read KEY...      read raw SMC keys
      smc list [PREFIX]    list SMC keys

    root-only write tests (auto-restore on exit / Ctrl-C):
      test adapter [secs]  cut adapter power via CHIE, watch battery take over
      test led             cycle the MagSafe LED via ACLC
      restore adapter|led  reset CHIE / ACLC to defaults (recovery)

    helper (installed daemon, over XPC):
      helper [status]      what the helper is doing
      helper limit N [S]   charge limit N% (sail S%, default 5)
      helper off           no limit
      helper discharge N   run from battery down to N% while plugged in
      helper boost N [H]   raise the limit to N% for H hours (default 24); `boost off` cancels
      helper led system|off
    """)
    exit(2)
}

func fmt(_ v: Double?, _ digits: Int = 1, _ unit: String = "") -> String {
    guard let v else { return "—" }
    return String(format: "%.\(digits)f", v) + unit
}

/// Right-aligns a Swift string. (Never pass Swift strings to `%s`: it crashes.)
func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : String(repeating: " ", count: width - s.count) + s
}

func fmtMinutes(_ m: Int?) -> String {
    guard let m else { return "—" }
    return "\(m / 60)h \(m % 60)m"
}

func openSMC() -> SMC? {
    do { return try SMC() } catch {
        FileHandle.standardError.write(Data("warning: \(error)\n".utf8))
        return nil
    }
}

func takeSnapshot(smc: SMC?) -> BatterySnapshot {
    do {
        return try BatteryReader().snapshot(temperature: smc?.batteryTemperature())
    } catch { fail("\(error)") }
}

func printReport() {
    let smc = openSMC()
    let s = takeSnapshot(smc: smc)

    let state: String
    if s.isCharging { state = "charging" }
    else if s.externalConnected { state = s.isFullyCharged ? "full, on adapter" : "on adapter, not charging" }
    else { state = "on battery" }

    print("Battery")
    print("  Charge            \(s.percent)%  (\(state))")
    if let r = s.notChargingReason, r != 0, !s.isCharging, s.externalConnected {
        print("  Not-charging code 0x\(String(r, radix: 16))")
    }
    print("  Cycles            \(s.cycleCount)\(s.designCycleCount.map { " / \($0) rated" } ?? "")")
    if let design = s.designCapacity {
        print("  Design capacity   \(design) mAh")
    }
    if let nominal = s.nominalChargeCapacity, let design = s.designCapacity {
        print("  Max capacity      \(nominal) mAh  (\(fmt(Double(nominal) / Double(design) * 100, 1, "%")) health)")
    }
    if let fcc = s.fullChargeCapacity, let design = s.designCapacity {
        print("  Full charge cap.  \(fcc) mAh  (\(fmt(Double(fcc) / Double(design) * 100, 1, "%")))")
    }
    if let rem = s.remainingCapacity { print("  Remaining         \(rem) mAh") }
    print("  Voltage           \(fmt(Double(s.voltage) / 1000, 2, " V"))")
    print("  Current           \(s.amperage) mA  (\(fmt(s.batteryWatts, 2, " W")))")
    print("  Temperature       \(fmt(s.temperature, 1, " °C"))")
    if let cells = smc?.cellVoltages(), !cells.isEmpty {
        let spread = (cells.max() ?? 0) - (cells.min() ?? 0)
        print("  Cells             \(cells.map { "\($0)" }.joined(separator: " / ")) mV  (spread \(spread) mV)")
    }
    if let lim = NativeChargeLimit.current() {
        print("  macOS charge limit \(lim.limit)%  (\(lim.reason))")
    }
    print("  Time to empty     \(fmtMinutes(s.timeToEmpty))")
    print("  Time to full      \(fmtMinutes(s.timeToFull))")

    print("\nPower")
    print("  Mac is using      \(fmt(s.systemWatts, 2, " W"))")
    if let pin = s.systemPowerIn { print("  From adapter      \(fmt(Double(pin) / 1000, 2, " W"))") }
    if let bp = s.batteryPower { print("  Battery power     \(fmt(Double(bp) / 1000, 2, " W"))") }

    if let a = s.adapter {
        print("\nCharger")
        print("  Type              \(a.description ?? "unknown")\(a.isWireless ? " (wireless)" : "")")
        print("  Rated             \(a.watts.map { "\($0) W" } ?? "—")")
        if let v = a.voltage, let c = a.current {
            print("  Negotiated        \(fmt(Double(v) / 1000, 0, " V")) × \(fmt(Double(c) / 1000, 2, " A"))")
        }
        if !a.profiles.isEmpty {
            let list = a.profiles.map { "\($0.voltage / 1000)V/\(fmt(Double($0.maxCurrent) / 1000, 2))A" }
            print("  PD profiles       \(list.joined(separator: ", "))")
        }
    }
}

func watch(interval: Double) {
    let smc = openSMC()
    print("time      %    mac W   batt W   adapter W   temp")
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss"
    while true {
        let s = takeSnapshot(smc: smc)
        let line = [
            df.string(from: s.timestamp),
            String(format: "%3d", s.percent),
            pad(fmt(s.systemWatts, 2), 7),
            pad(fmt(s.batteryWatts, 2), 8),
            pad(fmt(s.systemPowerIn.map { Double($0) / 1000 }, 2), 11),
            pad(fmt(s.temperature, 1), 6),
        ].joined(separator: " ")
        print(line)
        Thread.sleep(forTimeInterval: interval)
    }
}

func smcCommand(_ args: ArraySlice<String>) {
    guard let sub = args.first else { usage() }
    guard let smc = openSMC() else { fail("SMC unavailable") }

    switch sub {
    case "probe":
        print("KEY   PRESENT  TYPE  RAW               VALUE    PURPOSE")
        for r in smc.probeChargeControl() {
            let present = r.present ? "yes" : (r.error == nil ? "no" : "error")
            let type = r.value?.type ?? ""
            let raw = r.value?.hex ?? (r.error ?? "")
            let value = r.value?.number.map { fmt($0, 2) } ?? ""
            print("\(r.entry.key)  \(present.padding(toLength: 7, withPad: " ", startingAt: 0))  "
                + "\(type.padding(toLength: 4, withPad: " ", startingAt: 0))  "
                + "\(raw.padding(toLength: 16, withPad: " ", startingAt: 0))  "
                + "\(value.padding(toLength: 7, withPad: " ", startingAt: 0))  \(r.entry.purpose)")
        }
    case "read":
        let keys = args.dropFirst()
        guard !keys.isEmpty else { usage() }
        for name in keys {
            guard let key = SMCKey(string: name) else { print("\(name): not a 4-character key"); continue }
            do {
                let v = try smc.read(key)
                print("\(key)  [\(v.type)]  \(v.hex)\(v.number.map { "  = \(fmt($0, 3))" } ?? "")")
            } catch {
                print("\(key)  \(error)")
            }
        }
    case "list":
        let prefix = args.dropFirst().first ?? ""
        do {
            let keys = try smc.allKeys().filter { $0.description.hasPrefix(prefix) }
            for key in keys {
                if let v = smc.readIfPresent(key) {
                    print("\(key)  [\(v.type)]  \(v.hex)\(v.number.map { "  = \(fmt($0, 3))" } ?? "")")
                } else {
                    print("\(key)  (unreadable)")
                }
            }
            print("\(keys.count) keys")
        } catch { fail("\(error)") }
    default:
        usage()
    }
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "battery", nil:
    printReport()
case "watch":
    let interval = args.dropFirst().first.flatMap(Double.init) ?? 1
    watch(interval: max(0.2, interval))
case "json":
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(takeSnapshot(smc: openSMC()))
    print(String(decoding: data, as: UTF8.self))
case "smc":
    smcCommand(args.dropFirst())
case "test":
    let rest = args.dropFirst()
    switch rest.first {
    case "adapter": testAdapter(seconds: rest.dropFirst().first.flatMap(Int.init).map { min(max($0, 1), 60) } ?? 10)
    case "led": testLED()
    default: usage()
    }
case "ioreport":
    // Discovery: list channels in a group with their 1-second deltas.
    let group = args.dropFirst().first ?? "Energy Model"
    guard let s = IOReportSampler(groups: [group]) else { fail("IOReport group '\(group)' unavailable") }
    _ = s.next()
    Thread.sleep(forTimeInterval: args.dropFirst(2).first.flatMap(Double.init) ?? 1)
    guard let (chs, secs) = s.next() else { fail("no sample") }
    for c in chs {
        let v: String
        if let j = c.joules { v = fmt(j / secs, 3, " W") }
        else if let raw = c.value { v = "\(raw) \(c.unit)" }
        else { v = c.states.filter { $0.residency > 0 }.map { "\($0.name)=\($0.residency)" }.joined(separator: " ") }
        print("\(c.subgroup.isEmpty ? "-" : c.subgroup) | \(c.name) | \(v) [raw \(c.value.map(String.init) ?? "-") \(c.unit)]")
    }
case "apps":
    // Top apps by energy over an interval (helpers rolled up into their app).
    let secs = args.dropFirst().first.flatMap(Double.init) ?? 3
    let sampler = ProcessSampler()
    _ = sampler.next()
    Thread.sleep(forTimeInterval: secs)
    let procs = sampler.next()
    let apps = sampler.groupByApp(procs)
    let system = openSMC()?.readIfPresent("PSTR")?.number
    print("Top apps over \(fmt(secs, 0)) s (Mac total now: \(fmt(system, 2, " W")), \(procs.count) active processes)")
    print("APP                              WATTS    CPU%   WAKE/s   DISK KB/s  PROCS")
    for a in apps.prefix(15) {
        print("\(a.name.padding(toLength: 30, withPad: " ", startingAt: 0))  \(pad(fmt(a.watts, 3), 7))  "
            + "\(pad(fmt(a.cpuPercent, 1), 6))  \(pad(fmt(a.wakeupsPerSecond, 0), 7))  "
            + "\(pad(fmt(a.diskBytesPerSecond / 1024, 0), 10))  \(pad("\(a.pids.count)", 5))")
    }
    if geteuid() != 0 { print("(only your processes are visible; system processes need the root helper)") }
case "system":
    let st = SystemStateReader.read()
    print("System")
    print("  Brightness        \(st.builtInBrightness.map { fmt($0 * 100, 0, "%") } ?? "—")")
    print("  Displays          \(st.activeDisplays) active, \(st.externalDisplays) external")
    print("  Lid               \(st.lidClosed.map { $0 ? "closed" : "open" } ?? "—")")
    print("  Thermal state     \(st.thermalState.rawValue)")
    print("  Low Power Mode    \(st.lowPowerMode ? "on" : "off")")
    print("  Last wake         \(st.wakeType ?? "—") — \(st.lastWakeReason ?? "—")")
    print("  Last sleep        \(st.lastSleepReason ?? "—")")
    print("\nKeeping the Mac awake")
    for a in SystemStateReader.assertions() {
        print("  \(a.processName.padding(toLength: 22, withPad: " ", startingAt: 0)) \(a.type.padding(toLength: 34, withPad: " ", startingAt: 0)) \(a.name)")
    }
case "record":
    // Records to a database: btdiag record [minutes] [path]. Short flush for a quick demo.
    let minutes = args.dropFirst().first.flatMap(Double.init) ?? 2
    let url = args.dropFirst(2).first.map { URL(fileURLWithPath: $0) } ?? HistoryStore.defaultURL
    do {
        let store = try HistoryStore(url: url)
        let rec = Recorder(store: store, flushInterval: 30)
        let start = Date()
        print("Recording to \(url.path) for \(fmt(minutes, 0)) min (row every 30 s)...")
        while Date().timeIntervalSince(start) < minutes * 60 {
            if try rec.tick() {
                let top = rec.latestApps.prefix(3).map { "\($0.name) \(fmt($0.watts, 2, " W"))" }.joined(separator: ", ")
                print("  row written: Mac \(fmt(rec.latestSystemWatts, 2, " W")) — top: \(top)")
            }
            Thread.sleep(forTimeInterval: 5)
        }
        let rows = try store.samples(since: start.addingTimeInterval(-120))
        print("\(rows.count) samples. Top apps since start:")
        for a in try store.topApps(since: start.addingTimeInterval(-120), limit: 5) {
            print("  \(a.app.padding(toLength: 28, withPad: " ", startingAt: 0)) \(fmt(a.joules, 1, " J"))  CPU \(fmt(a.cpuSeconds, 1, " s"))")
        }
    } catch { fail("\(error)") }
case "restore":
    restoreDefaults(args.dropFirst().first)
case "helper":
    helperCommand(args.dropFirst())
default:
    usage()
}
