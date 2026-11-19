import CIOReport
import Foundation

/// One channel's change over a sampling interval.
public struct IOReportChannelDelta: Sendable {
    public let group: String
    public let subgroup: String
    public let name: String
    public let unit: String
    /// Simple channels: the integer delta (e.g. energy in `unit`).
    public let value: Int64?
    /// State channels: residency per state name (e.g. GPU P-states), in ticks.
    public let states: [(name: String, residency: Int64)]

    /// Converts an energy delta to joules based on its unit label.
    public var joules: Double? {
        guard let value else { return nil }
        switch unit.trimmingCharacters(in: .whitespaces) {
        case "J": return Double(value)
        case "mJ": return Double(value) / 1e3
        case "uJ", "µJ": return Double(value) / 1e6
        case "nJ": return Double(value) / 1e9
        default: return nil
        }
    }
}

/// Subscribes to IOReport channel groups and returns per-interval deltas.
/// Unprivileged. Not thread-safe; keep one per actor/thread.
public final class IOReportSampler {
    private let handle: OpaquePointer
    private var last: (sample: CFDictionary, time: ContinuousClock.Instant)?

    public static var isAvailable: Bool { ior_available() }

    public init?(groups: [String]) {
        guard let h = ior_create(groups as CFArray) else { return nil }
        handle = h
    }

    deinit { ior_destroy(handle) }

    /// Returns the channel deltas since the previous call, plus the elapsed seconds.
    /// The first call primes the sampler and returns nil.
    public func next() -> (channels: [IOReportChannelDelta], seconds: Double)? {
        guard let now = ior_sample(handle) else { return nil }
        let t = ContinuousClock.now
        defer { last = (now, t) }
        guard let prev = last, let delta = ior_delta(prev.sample, now) else { return nil }
        let elapsed = t - prev.time
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return (Self.decode(delta), seconds)
    }

    static func decode(_ sample: CFDictionary) -> [IOReportChannelDelta] {
        guard let array = ior_channels(sample) as [AnyObject]? else { return [] }
        return array.compactMap { item in
            let ch = item as! CFDictionary
            let format = ior_format(ch)
            var states: [(String, Int64)] = []
            if format == 2 {
                let n = ior_state_count(ch)
                for i in 0..<max(0, n) {
                    states.append(((ior_state_name(ch, i) as String?) ?? "\(i)", ior_state_residency(ch, i)))
                }
            }
            return IOReportChannelDelta(
                group: (ior_group(ch) as String?) ?? "",
                subgroup: (ior_subgroup(ch) as String?) ?? "",
                name: (ior_name(ch) as String?) ?? "",
                unit: (ior_unit(ch) as String?) ?? "",
                value: format == 1 ? ior_int_value(ch) : nil,
                states: states.map { (name: $0.0, residency: $0.1) }
            )
        }
    }
}
