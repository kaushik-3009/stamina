// `btdiag helper …` — drive the installed helper over XPC (no sudo needed).
// btdiag must be signed with identifier app.getstamina.btdiag (`make diag`).

import ChargeControl
import Foundation

func helperCommand(_ args: ArraySlice<String>) {
    let client = HelperClient()
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var code: Int32 = 0

    func printStatus(_ s: HelperStatus) {
        let c = s.config
        print("helper \(s.version)")
        print("  limit       \(c.limit >= 100 ? "off" : "\(c.limit)%  (resume at \(c.resumeAt)%)")")
        if let d = c.dischargeTo { print("  discharge   to \(d)%") }
        print("  LED         \(c.led.rawValue)")
        print("  adapter     \(s.adapterCut ? "OFF (running on battery)" : "on")")
        print("  battery     \(s.percent.map { "\($0)%" } ?? "—")  \(s.pluggedIn ? "plugged in" : "unplugged")")
        print("  now         \(s.reason)")
        if let e = s.lastError { print("  error       \(e)") }
    }

    func change(_ f: @escaping @Sendable (inout ChargeConfig) -> Void) {
        Task {
            do {
                var c = try await client.status().config
                f(&c)
                try await client.apply(c)
                try await Task.sleep(for: .milliseconds(300))
                printStatus(try await client.status())
            } catch { print("error: \(error)"); code = 1 }
            sem.signal()
        }
    }

    switch args.first {
    case "status", nil:
        Task {
            do { printStatus(try await client.status()) } catch { print("error: \(error)"); code = 1 }
            sem.signal()
        }
    case "limit":
        guard let n = args.dropFirst().first.flatMap(Int.init) else { usage() }
        let sail = args.dropFirst(2).first.flatMap(Int.init)
        change { c in c.limit = n; if let sail { c.sailRange = sail } }
    case "off":
        change { c in c.limit = 100; c.dischargeTo = nil }
    case "discharge":
        guard let n = args.dropFirst().first.flatMap(Int.init) else { usage() }
        change { c in c.dischargeTo = n }
    case "boost":   // boost N HOURS | boost off
        if args.dropFirst().first == "off" { change { c in c.boost = nil }; break }
        guard let n = args.dropFirst().first.flatMap(Int.init) else { usage() }
        let h = args.dropFirst(2).first.flatMap(Double.init) ?? 24
        change { c in c.boost = .init(target: n, until: Date().addingTimeInterval(h * 3600)) }
    case "led":
        guard let m = args.dropFirst().first.flatMap(ChargeConfig.LEDMode.init(rawValue:)) else { usage() }
        change { c in c.led = m }
    default:
        usage()
    }
    sem.wait()
    exit(code)
}
