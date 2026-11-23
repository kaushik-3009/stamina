import Foundation
import IOKit

/// Battery levels of connected accessories: Magic Mouse / Keyboard / Trackpad
/// from IORegistry (instant), AirPods and other Bluetooth audio from
/// `system_profiler` (slow, so callers run it in the background).
public struct DeviceBattery: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case mouse, keyboard, trackpad, headphones, other }
    public struct Part: Sendable, Equatable {
        public var label: String
        public var percent: Int
        public init(label: String, percent: Int) { self.label = label; self.percent = percent }
    }

    public var id: String { name }
    public var name: String
    public var kind: Kind
    /// The main level, or the lowest earbud for headphones.
    public var percent: Int
    /// Left / right / case for earbuds; empty otherwise.
    public var parts: [Part]
    public var charging: Bool

    public init(name: String, kind: Kind, percent: Int, parts: [Part] = [], charging: Bool = false) {
        self.name = name; self.kind = kind; self.percent = percent; self.parts = parts; self.charging = charging
    }

    public var symbol: String {
        switch kind {
        case .mouse: "magicmouse"
        case .keyboard: "keyboard"
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .headphones: name.localizedCaseInsensitiveContains("max") ? "headphones" : "airpods"
        case .other: "dot.radiowaves.left.and.right"
        }
    }

    static func kind(for name: String, hint: String? = nil) -> Kind {
        let s = (hint ?? "") + " " + name
        if s.localizedCaseInsensitiveContains("mouse") { return .mouse }
        if s.localizedCaseInsensitiveContains("trackpad") { return .trackpad }
        if s.localizedCaseInsensitiveContains("keyboard") { return .keyboard }
        if ["headphone", "headset", "airpods", "beats", "earbud", "speaker"].contains(where: { s.localizedCaseInsensitiveContains($0) }) {
            return .headphones
        }
        return .other
    }
}

public enum DeviceBatteries {
    /// Accessories that report `BatteryPercent` through the HID stack.
    public static func readHID() -> [DeviceBattery] {
        var out: [DeviceBattery] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS
        else { return out }
        defer { IOObjectRelease(it) }
        var s = IOIteratorNext(it)
        while s != 0 {
            func prop(_ k: String) -> Any? {
                IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let pct = (prop("BatteryPercent") as? NSNumber)?.intValue,
               let name = prop("Product") as? String, !name.isEmpty, !out.contains(where: { $0.name == name }) {
                out.append(DeviceBattery(name: name, kind: DeviceBattery.kind(for: name), percent: min(max(pct, 0), 100)))
            }
            IOObjectRelease(s)
            s = IOIteratorNext(it)
        }
        return out
    }

    /// Connected Bluetooth devices with a battery level. Takes a second or two.
    public static func readBluetooth(timeout: TimeInterval = 8) -> [DeviceBattery] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "basic"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { if p.isRunning { p.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseProfiler(data)
    }

    /// Parses `system_profiler SPBluetoothDataType -json`.
    public static func parseProfiler(_ data: Data) -> [DeviceBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [DeviceBattery] = []
        for c in controllers {
            for entry in (c["device_connected"] as? [[String: Any]]) ?? [] {
                for (name, value) in entry {
                    guard let props = value as? [String: Any] else { continue }
                    func level(_ k: String) -> Int? {
                        (props[k] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
                    }
                    var parts: [DeviceBattery.Part] = []
                    if let l = level("device_batteryLevelLeft") { parts.append(.init(label: "Left", percent: l)) }
                    if let r = level("device_batteryLevelRight") { parts.append(.init(label: "Right", percent: r)) }
                    if let c = level("device_batteryLevelCase") { parts.append(.init(label: "Case", percent: c)) }
                    let main = level("device_batteryLevelMain") ?? level("device_batteryLevel")
                    let buds = parts.filter { $0.label != "Case" }.map(\.percent)
                    guard let pct = main ?? buds.min() ?? parts.first?.percent else { continue }
                    out.append(DeviceBattery(name: name, kind: DeviceBattery.kind(for: name, hint: props["device_minorType"] as? String),
                                             percent: pct, parts: parts))
                }
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    /// HID readings win (they're live); Bluetooth adds what HID can't see.
    public static func merge(hid: [DeviceBattery], bluetooth: [DeviceBattery]) -> [DeviceBattery] {
        hid + bluetooth.filter { b in !hid.contains { $0.name == b.name } }
    }
}
