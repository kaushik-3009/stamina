import Foundation

/// macOS 26.4+ native charge limit (System Settings → Battery → Charge Limit).
/// powerd stores its active policies as an NSKeyedArchiver blob inside a
/// world-readable plist, so this read needs no privileges.
public struct NativeChargeLimit: Sendable, Equatable {
    public var limit: Int            // percent, 80–100
    public var reason: String        // e.g. "manualChargeLimit"

    public init(limit: Int, reason: String) { self.limit = limit; self.reason = reason }

    public static let plistPath = "/Library/Preferences/com.apple.powerd.charging.plist"

    public static func current() -> NativeChargeLimit? {
        guard let outer = NSDictionary(contentsOfFile: plistPath),
              let blob = outer["policies"] as? Data else { return nil }
        return parse(archive: blob)
    }

    /// Walks the keyed archive by hand (the ChargeCtrlPolicy class isn't linkable).
    static func parse(archive: Data) -> NativeChargeLimit? {
        guard let root = try? PropertyListSerialization.propertyList(from: archive, format: nil) as? [String: Any],
              let objects = root["$objects"] as? [Any] else { return nil }
        func string(_ ref: Any?) -> String? {
            if let s = ref as? String { return s }
            // CFKeyedArchiverUID isn't public; its description ends in "value = N}".
            guard let ref, let n = Int(String(describing: ref).split(separator: "=").last?
                .trimmingCharacters(in: CharacterSet(charactersIn: " }")) ?? ""),
                  objects.indices.contains(n) else { return nil }
            return objects[n] as? String
        }
        let policies = objects.compactMap { $0 as? [String: Any] }.filter { $0["soclimit"] != nil }
        let active = policies.filter { ($0["terminated"] as? Bool) != true }
        guard let p = active.min(by: { ($0["soclimit"] as? Int ?? 100) < ($1["soclimit"] as? Int ?? 100) }),
              let limit = p["soclimit"] as? Int else { return nil }
        return NativeChargeLimit(limit: limit, reason: string(p["reason"]) ?? "unknown")
    }
}
