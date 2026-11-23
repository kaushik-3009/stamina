import Darwin
import Foundation

/// Per-process resource use over one sampling interval.
public struct ProcessUsage: Sendable, Equatable {
    public let pid: pid_t
    public let name: String
    public let path: String?
    /// The process macOS holds responsible (e.g. Chrome for "Chrome Helper").
    public let responsiblePID: pid_t
    public let cpuSeconds: Double
    public let energyJoules: Double?      // CPU energy; nil when the kernel reports no energy data
    /// This process's share of the GPU's measured energy (by its share of GPU time).
    public var gpuJoules: Double = 0
    public var gpuSeconds: Double = 0
    public let wakeups: UInt64            // idle + interrupt wakeups
    public let diskBytesRead: UInt64
    public let diskBytesWritten: UInt64
    public let interval: Double

    public var cpuPercent: Double { interval > 0 ? cpuSeconds / interval * 100 : 0 }
    public var watts: Double? {
        guard energyJoules != nil || gpuJoules > 0 else { return nil }
        return interval > 0 ? ((energyJoules ?? 0) + gpuJoules) / interval : 0
    }
    public var gpuWatts: Double { interval > 0 ? gpuJoules / interval : 0 }
    public var wakeupsPerSecond: Double { interval > 0 ? Double(wakeups) / interval : 0 }
}

/// Usage rolled up to the app the user would recognise.
public struct AppUsage: Sendable, Equatable {
    public let name: String
    public let bundlePath: String?
    public let pids: [pid_t]
    public let cpuPercent: Double
    public let watts: Double?
    /// The GPU part of `watts`.
    public var gpuWatts: Double = 0
    public let wakeupsPerSecond: Double
    public let diskBytesPerSecond: Double
}

/// Samples every visible process with `proc_pid_rusage`. Unprivileged it sees the
/// user's own processes; run as root (the helper) it sees everything.
/// Cost: roughly 1–3 ms for ~600 processes.
public final class ProcessSampler {
    struct Raw {
        let startTime: UInt64
        let cpuTicks: UInt64
        let energyNJ: UInt64
        let wakeups: UInt64
        let diskRead: UInt64
        let diskWrite: UInt64
    }

    private var last: [pid_t: Raw] = [:]
    private var lastTime: ContinuousClock.Instant?
    private var lastGPU: [pid_t: UInt64] = [:]
    private let gpuEnergy = IOReportSampler(groups: ["Energy Model"])
    private var nameCache: [pid_t: (start: UInt64, name: String, path: String?, responsible: pid_t)] = [:]
    private let ticksToSeconds: Double

    public init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        // rusage times are in mach absolute time units on Apple Silicon.
        ticksToSeconds = Double(tb.numer) / Double(tb.denom) / 1e9
    }

    /// Usage since the previous call. The first call primes and returns [].
    public func next() -> [ProcessUsage] {
        let now = ContinuousClock.now
        var current: [pid_t: Raw] = [:]
        for pid in Self.allPIDs() {
            if let raw = Self.rusage(pid) { current[pid] = raw }
        }
        let gpuNow = GPUClientTimes.read()
        let gpuJ = gpuEnergy?.next().map { chs, _ in chs.first { $0.name == "GPU Energy" }?.joules ?? 0 } ?? 0
        var gpuDelta: [pid_t: UInt64] = [:]
        for (pid, ns) in gpuNow { if let p = lastGPU[pid], ns > p { gpuDelta[pid] = ns - p } }
        let gpuTotal = Double(gpuDelta.values.reduce(0, +))
        defer {
            lastGPU = gpuNow
            last = current
            lastTime = now
            nameCache = nameCache.filter { current[$0.key]?.startTime == $0.value.start }
        }
        guard let lastTime else { return [] }
        let d = now - lastTime
        let interval = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18

        var out: [ProcessUsage] = []
        for (pid, cur) in current {
            // Skip new processes and PID reuse: need two readings of the same process.
            guard let prev = last[pid], prev.startTime == cur.startTime else { continue }
            let cpu = cur.cpuTicks &- prev.cpuTicks
            let energy = cur.energyNJ &- prev.energyNJ
            let wake = cur.wakeups &- prev.wakeups
            let gpuNS = gpuDelta[pid] ?? 0
            guard cpu > 0 || energy > 0 || wake > 0 || gpuNS > 0 else { continue }
            let info = identity(pid, start: cur.startTime)
            var u = ProcessUsage(
                pid: pid, name: info.name, path: info.path, responsiblePID: info.responsible,
                cpuSeconds: Double(cpu) * ticksToSeconds,
                energyJoules: cur.energyNJ == 0 ? nil : Double(energy) / 1e9,
                wakeups: wake,
                diskBytesRead: cur.diskRead &- prev.diskRead,
                diskBytesWritten: cur.diskWrite &- prev.diskWrite,
                interval: interval
            )
            if gpuNS > 0 {
                u.gpuSeconds = Double(gpuNS) / 1e9
                if gpuTotal > 0 { u.gpuJoules = gpuJ * Double(gpuNS) / gpuTotal }
            }
            out.append(u)
        }
        return out.sorted { ($0.watts ?? $0.cpuPercent) > ($1.watts ?? $1.cpuPercent) }
    }

    /// Groups helper processes under their responsible app.
    public func groupByApp(_ usage: [ProcessUsage]) -> [AppUsage] {
        let groups = Dictionary(grouping: usage, by: \.responsiblePID)
        return groups.map { rpid, procs in
            let owner = procs.first { $0.pid == rpid }
            let ownerPath = owner?.path ?? nameCache[rpid]?.path ?? Self.path(of: rpid)
            let bundle = ownerPath.flatMap(Self.appBundle)
            let name = bundle.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
                ?? owner?.name ?? nameCache[rpid]?.name ?? procs[0].name
            let interval = procs[0].interval
            let watts = procs.compactMap(\.watts)
            var app = AppUsage(
                name: name, bundlePath: bundle, pids: procs.map(\.pid),
                cpuPercent: procs.reduce(0) { $0 + $1.cpuPercent },
                watts: watts.isEmpty ? nil : watts.reduce(0, +),
                wakeupsPerSecond: procs.reduce(0) { $0 + $1.wakeupsPerSecond },
                diskBytesPerSecond: interval > 0
                    ? Double(procs.reduce(UInt64(0)) { $0 + $1.diskBytesRead + $1.diskBytesWritten }) / interval : 0
            )
            app.gpuWatts = procs.reduce(0) { $0 + $1.gpuWatts }
            return app
        }
        .sorted { ($0.watts ?? $0.cpuPercent) > ($1.watts ?? $1.cpuPercent) }
    }

    // MARK: - Kernel calls

    static func allPIDs() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        return Array(pids.prefix(Int(max(0, got)))).filter { $0 > 0 }
    }

    static func rusage(_ pid: pid_t) -> Raw? {
        var info = rusage_info_v6()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard rc == 0 else { return nil }
        return Raw(
            startTime: info.ri_proc_start_abstime,
            cpuTicks: info.ri_user_time &+ info.ri_system_time,
            energyNJ: info.ri_energy_nj,
            wakeups: info.ri_pkg_idle_wkups &+ info.ri_interrupt_wkups,
            diskRead: info.ri_diskio_bytesread,
            diskWrite: info.ri_diskio_byteswritten
        )
    }

    private func identity(_ pid: pid_t, start: UInt64) -> (name: String, path: String?, responsible: pid_t) {
        if let c = nameCache[pid], c.start == start { return (c.name, c.path, c.responsible) }
        let path = Self.path(of: pid)
        var buf = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buf, UInt32(buf.count))
        var name = Self.string(buf)
        if name.isEmpty { name = path.map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)" }
        let responsible = Self.responsiblePID(pid)
        nameCache[pid] = (start, name, path, responsible)
        return (name, path, responsible)
    }

    public static func path(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? string(buf) : nil
    }

    /// NUL-terminated C buffer to String.
    static func string(_ buf: [CChar]) -> String {
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Outermost "*.app" bundle in a path, e.g. ".../Google Chrome.app".
    public static func appBundle(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil)
        else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    // responsibility_get_pid_responsible_for_pid is exported by libsystem but not in the SDK headers.
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    static func responsiblePID(_ pid: pid_t) -> pid_t {
        guard let fn = responsibleFn else { return pid }
        let r = fn(pid)
        return r > 0 ? r : pid
    }
}
