import Foundation
import IOKit

/// Per-process GPU time from the GPU driver's user clients in IORegistry
/// (the `AppUsage` → `accumulatedGPUTime` the driver keeps for each process that
/// opened the GPU). Readable without privileges. Used to split the GPU's
/// measured energy across apps, which `proc_pid_rusage` doesn't count.
public enum GPUClientTimes {
    /// Accumulated GPU time per PID, in nanoseconds.
    public static func read() -> [pid_t: UInt64] {
        var out: [pid_t: UInt64] = [:]
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS
        else { return out }
        defer { IOObjectRelease(services) }
        var accel = IOIteratorNext(services)
        while accel != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accel, kIOServicePlane, &children) == KERN_SUCCESS {
                var client = IOIteratorNext(children)
                while client != 0 {
                    if let (pid, ns) = usage(of: client) { out[pid, default: 0] += ns }
                    IOObjectRelease(client)
                    client = IOIteratorNext(children)
                }
                IOObjectRelease(children)
            }
            IOObjectRelease(accel)
            accel = IOIteratorNext(services)
        }
        return out
    }

    private static func usage(of entry: io_registry_entry_t) -> (pid_t, UInt64)? {
        func prop(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        // "pid 437, WindowServer"
        guard let creator = prop("IOUserClientCreator") as? String,
              creator.hasPrefix("pid "),
              let pid = pid_t(creator.dropFirst(4).prefix { $0.isNumber }),
              let apps = prop("AppUsage") as? [[String: Any]], !apps.isEmpty else { return nil }
        let ns = apps.reduce(UInt64(0)) { $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value) ?? 0) }
        return (pid, ns)
    }
}
