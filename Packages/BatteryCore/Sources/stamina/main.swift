// `stamina`: the command-line side of Stamina.
// Battery readings work on their own; charge control talks to the installed
// helper, which only accepts this binary when it is signed as app.getstamina.cli.

import BatteryCore
import ChargeControl
import Foundation

let usageText = """
usage: stamina <command>

  status                 battery, power and charge control at a glance
  apps [seconds]         apps using the most energy right now (default 3 s sample)
  json                   battery snapshot as JSON

  limit <percent>        charge limit (50–100); `limit off` removes it
  boost <percent> [h]    charge past the limit for h hours (default 24); `boost off` cancels
  discharge <percent>    run on battery down to percent while plugged in; `discharge off` stops
  light off|on           MagSafe charging light
  keyboard <0-100>       keyboard backlight brightness
  devices                mouse, keyboard, AirPods and other accessory batteries
  export minutes|hours|apps   history as CSV (to stdout)

"""

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("stamina: \(msg)\n".utf8))
    exit(1)
}

func usage() -> Never {
    print(usageText, terminator: "")
    exit(2)
}

func pct(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }
func watts(_ w: Double?) -> String { w.map { String(format: $0 < 1 ? "%.2f W" : "%.1f W", $0) } ?? "—" }

func readBattery() -> BatterySnapshot {
    do { return try BatteryReader().snapshot() } catch { fail("can't read the battery: \(error)") }
}

/// Runs an async block to completion from the synchronous top level.
func run(_ body: @escaping @Sendable () async throws -> Void) -> Never {
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var failure: Error?
    Task {
        do { try await body() } catch { failure = error }
        sem.signal()
    }
    sem.wait()
    if let failure {
        fail("\(failure)\nIs the charge helper installed? Open Stamina → Settings → General → Run setup again.")
    }
    exit(0)
}

func helperLines(_ s: HelperStatus) -> [String] {
    let c = s.config
    var out = ["Limit      " + (c.limit >= 100 ? "off" : "\(c.limit)% (resumes at \(c.resumeAt)%)")]
    if let b = c.boost, b.until > Date() {
        out.append("Boost      to \(b.target)% until \(b.until.formatted(date: .omitted, time: .shortened))")
    }
    if let d = c.dischargeTo { out.append("Discharge  to \(d)%") }
    out.append("Light      \(c.led == .off ? "off" : "on")")
    out.append("Now        \(s.reason)")
    if let e = s.lastError { out.append("Error      \(e)") }
    return out
}

func change(_ f: @escaping @Sendable (inout ChargeConfig) -> Void) -> Never {
    run {
        let client = HelperClient()
        let old = try await client.status().config
        var c = old
        f(&c)
        AppleLimitSync.willApply(&c, old: old)
        try await client.apply(c)
        AppleLimitSync.didApply(c, old: old)
        try await Task.sleep(for: .milliseconds(400))
        helperLines(try await client.status()).forEach { print($0) }
    }
}

func percentArg(_ s: String?, _ range: ClosedRange<Int>) -> Int {
    guard let s, let n = Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "%"))), range.contains(n) else {
        fail("expected a percent between \(range.lowerBound) and \(range.upperBound)")
    }
    return n
}

let args = Array(CommandLine.arguments.dropFirst())

switch args.first {
case nil, "status":
    let b = readBattery()
    let state = b.isCharging ? "charging" : b.externalConnected ? "plugged in, not charging" : "on battery"
    print("Battery    \(b.percent)%  \(state)")
    if let h = b.health { print("Health     \(pct(h))  ·  \(b.cycleCount) cycles") }
    if let t = b.temperature { print(String(format: "Temp       %.0f °C", t)) }
    print("Power      \(watts(b.systemLoad.map { Double($0) / 1000 }))")
    if let m = b.isCharging ? b.timeToFull : b.timeToEmpty {
        print("Time       \(m / 60) h \(m % 60) min \(b.isCharging ? "to full" : "left")")
    }
    if let k = KeyboardBacklight.shared.read() { print("Keyboard   \(pct(k.brightness))\(k.suppressed ? " (off, room is bright)" : "")") }
    run {
        if let s = try? await HelperClient().status() {
            helperLines(s).forEach { print($0) }
        } else {
            print("Helper     not installed (charge control unavailable)")
        }
    }

case "json":
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    enc.dateEncodingStrategy = .iso8601
    guard let data = try? enc.encode(readBattery()) else { fail("encoding failed") }
    print(String(decoding: data, as: UTF8.self))

case "apps":
    let secs = args.dropFirst().first.flatMap(Double.init) ?? 3
    let sampler = ProcessSampler()
    _ = sampler.next()
    Thread.sleep(forTimeInterval: max(1, min(30, secs)))
    let apps = sampler.groupByApp(sampler.next())
        .filter { ($0.watts ?? 0) > 0.01 || $0.cpuPercent > 1 }
        .sorted { ($0.watts ?? 0) > ($1.watts ?? 0) }
        .prefix(10)
    if apps.isEmpty { print("Nothing is using noticeable power.") }
    let width = min(28, apps.map(\.name.count).max() ?? 10)
    for a in apps {
        let name = a.name.count > width ? String(a.name.prefix(width - 1)) + "…" : a.name
        print(name.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + watts(a.watts)
              + String(format: "   %4.0f%% CPU", a.cpuPercent)
              + (a.gpuWatts >= 0.01 ? "   GPU " + watts(a.gpuWatts) : ""))
    }

case "limit":
    if args.dropFirst().first == "off" { change { $0.limit = 100 } }
    let n = percentArg(args.dropFirst().first, 50...100)
    change { $0.limit = n }

case "boost":
    if args.dropFirst().first == "off" { change { $0.boost = nil } }
    let n = percentArg(args.dropFirst().first, 50...100)
    let h = args.dropFirst(2).first.flatMap(Double.init) ?? 24
    change { $0.boost = .init(target: n, until: Date().addingTimeInterval(h * 3600)) }

case "discharge":
    if args.dropFirst().first == "off" { change { $0.dischargeTo = nil } }
    let n = percentArg(args.dropFirst().first, 10...95)
    change { $0.dischargeTo = n }

case "light":
    switch args.dropFirst().first {
    case "off": change { $0.led = .off }
    case "on": change { $0.led = .system }
    default: usage()
    }

case "keyboard":
    let n = percentArg(args.dropFirst().first, 0...100)
    guard KeyboardBacklight.shared.isAvailable else { fail("this Mac has no keyboard backlight Stamina can control") }
    KeyboardBacklight.shared.setBrightness(Double(n) / 100)
    print("Keyboard   \(n)%")

case "devices":
    let found = DeviceBatteries.merge(hid: DeviceBatteries.readHID(), bluetooth: DeviceBatteries.readBluetooth())
    if found.isEmpty { print("No accessories with a battery are connected.") }
    for d in found {
        let parts = d.parts.isEmpty ? "\(d.percent)%" : d.parts.map { "\($0.label) \($0.percent)%" }.joined(separator: "  ")
        print(d.name.padding(toLength: 28, withPad: " ", startingAt: 0) + parts)
    }

case "export":
    guard let store = try? HistoryStore(url: HistoryStore.defaultURL) else {
        FileHandle.standardError.write(Data("No history found. Is Stamina running?\n".utf8)); exit(1)
    }
    switch args.dropFirst().first ?? "hours" {
    case "minutes": print(CSVExport.samples((try? store.samples(since: .distantPast)) ?? []), terminator: "")
    case "hours": print(CSVExport.hours((try? store.hourDetails(since: .distantPast)) ?? []), terminator: "")
    case "apps": print(CSVExport.apps((try? store.topApps(since: Date().addingTimeInterval(-30 * 86_400), limit: 500)) ?? []), terminator: "")
    default: usage()
    }

case "-h", "--help", "help":
    print(usageText, terminator: "")

default:
    usage()
}
