import CoreGraphics
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Something the system or an app is doing that keeps the Mac (or its display) awake.
public struct PowerAssertion: Sendable, Equatable {
    public let pid: pid_t
    public let processName: String
    public let type: String          // e.g. PreventUserIdleDisplaySleep, PreventSystemSleep
    public let name: String          // the app's own description, e.g. "Playing video"

    /// Assertions that stop the display from sleeping are the expensive ones.
    public var keepsDisplayOn: Bool { type.contains("DisplaySleep") }

    public init(pid: pid_t, processName: String, type: String, name: String) {
        self.pid = pid; self.processName = processName; self.type = type; self.name = name
    }
}

/// Display, lid, thermal and power-mode state that explains battery drain.
public struct SystemState: Sendable, Equatable {
    public var builtInBrightness: Double?      // 0–1, nil if unreadable
    public var activeDisplays: Int
    public var externalDisplays: Int
    public var lidClosed: Bool?
    public var thermalState: ThermalLevel
    public var lowPowerMode: Bool
    public var lastWakeReason: String?
    public var lastSleepReason: String?
    public var wakeType: String?

    public enum ThermalLevel: String, Sendable, Codable {
        case nominal, fair, serious, critical
    }
}

public enum SystemStateReader {
    public static func read() -> SystemState {
        let root = rootDomain()
        let displays = activeDisplays()
        return SystemState(
            builtInBrightness: displays.builtIn.flatMap(brightness),
            activeDisplays: displays.all.count,
            externalDisplays: displays.all.count - (displays.builtIn == nil ? 0 : 1),
            lidClosed: root["AppleClamshellState"] as? Bool,
            thermalState: thermal(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            lastWakeReason: root["Wake Reason"] as? String,
            lastSleepReason: root["Last Sleep Reason"] as? String,
            wakeType: root["Wake Type"] as? String
        )
    }

    /// Every process currently holding a power assertion.
    public static func assertions() -> [PowerAssertion] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
              let dict = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return dict.flatMap { pidNum, list -> [PowerAssertion] in
            let pid = pid_t(pidNum.int32Value)
            let pname = ProcessSampler.path(of: pid).map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)"
            return list.map {
                PowerAssertion(
                    pid: pid, processName: pname,
                    type: $0["AssertType"] as? String ?? "?",
                    name: $0["AssertName"] as? String ?? ""
                )
            }
        }
        .sorted { ($0.keepsDisplayOn ? 0 : 1, $0.processName) < ($1.keepsDisplayOn ? 0 : 1, $1.processName) }
    }

    // MARK: - Pieces

    static func thermal() -> SystemState.ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .nominal
        }
    }

    static func rootDomain() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return props?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    public static func activeDisplays() -> (all: [CGDirectDisplayID], builtIn: CGDirectDisplayID?) {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return ([], nil) }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return ([], nil) }
        let all = Array(ids.prefix(Int(count)))
        return (all, all.first { CGDisplayIsBuiltin($0) != 0 })
    }

    // DisplayServices is private; resolved at runtime so a missing symbol just disables brightness.
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private static let getBrightness: GetBrightnessFn? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetBrightnessFn.self)
    }()

    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let setBrightnessFn: SetBrightnessFn? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: SetBrightnessFn.self)
    }()

    @discardableResult
    public static func setBrightness(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        guard let fn = setBrightnessFn else { return false }
        return fn(display, Float(max(0, min(1, value)))) == 0
    }

    public static func brightness(_ display: CGDirectDisplayID) -> Double? {
        guard let fn = getBrightness else { return nil }
        var value: Float = 0
        return fn(display, &value) == 0 ? Double(value) : nil
    }
}

/// Which apps have real windows (any Space, minimized included). Owner names
/// and bounds don't need Screen Recording permission.
public enum WindowList {
    public static func appsWithWindows() -> Set<String> {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        var out = Set<String>()
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let owner = w[kCGWindowOwnerName as String] as? String,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let h = b["Height"] as? Double, let wd = b["Width"] as? Double, h > 80, wd > 80 else { continue }
            out.insert(owner)
        }
        return out
    }
}
