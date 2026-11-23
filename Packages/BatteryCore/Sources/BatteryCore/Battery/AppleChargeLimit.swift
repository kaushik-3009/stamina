import Foundation
import ObjectiveC

/// macOS's own Charge Limit (System Settings → Battery, 80–95% on macOS 26.4+),
/// driven through the same private PowerUI client System Settings uses. It
/// works without admin rights. When it's on, macOS stops charging at the limit
/// and runs the Mac from the charger with the battery idle, which no SMC key
/// can do on macOS 27. Everything is looked up at runtime; if Apple changes it,
/// `read()` returns nil and Stamina falls back to cutting the charger.
public enum AppleChargeLimit {
    public struct State: Sendable, Equatable {
        public var enabled: Bool
        public var limit: Int
        public init(enabled: Bool, limit: Int) { self.enabled = enabled; self.limit = limit }
    }

    /// Limits macOS accepts below 100%.
    public static let steps = [80, 85, 90, 95]

    /// The macOS step for a Stamina limit, or nil when macOS can't hold it (below 80, or 100).
    public static func step(for limit: Int) -> Int? {
        guard (80...99).contains(limit) else { return nil }
        return min(95, limit / 5 * 5)
    }

    public static func read() -> State? {
        guard let c = client() else { return nil }
        guard let enabled = callUInt64(c, "isMCLCurrentlyEnabled:"), let limit = callUInt8(c, "getMCLLimitWithError:")
        else { return nil }
        return State(enabled: enabled != 0, limit: Int(limit))
    }

    /// Turns macOS's limit on at `limit` (one of `steps`). Returns false if macOS refused.
    @discardableResult
    public static func hold(at limit: Int) -> Bool {
        guard steps.contains(limit), let c = client() else { return false }
        let current = read()
        if current?.limit != limit, !callSet(c, "setMCLLimit:error:", UInt8(limit)) { return false }
        if current?.enabled != true, !callBool(c, "enableMCL:") { return false }
        return true
    }

    /// Turns macOS's limit off.
    @discardableResult
    public static func release() -> Bool {
        guard let c = client() else { return false }
        if read()?.enabled == false { return true }
        return callBool(c, "disableMCL:")
    }

    // MARK: Runtime plumbing

    private static let loaded: Bool = dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil

    private static func client() -> NSObject? {
        guard loaded, let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let initSel = NSSelectorFromString("initWithClientName:")
        guard cls.instancesRespond(to: initSel),
              let allocated = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              let c = allocated.perform(initSel, with: "app.getstamina.mac")?.takeUnretainedValue() as? NSObject
        else { return nil }
        return c
    }

    private typealias U64Fn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias U8Fn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias BoolFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool

    private static func imp(_ c: NSObject, _ name: String) -> (Selector, IMP)? {
        let sel = NSSelectorFromString(name)
        guard c.responds(to: sel) else { return nil }
        return (sel, c.method(for: sel))
    }
    private static func callUInt64(_ c: NSObject, _ n: String) -> UInt64? {
        guard let (sel, m) = imp(c, n) else { return nil }
        var err: NSError?
        let r = unsafeBitCast(m, to: U64Fn.self)(c, sel, &err)
        return err == nil ? r : nil
    }
    private static func callUInt8(_ c: NSObject, _ n: String) -> UInt8? {
        guard let (sel, m) = imp(c, n) else { return nil }
        var err: NSError?
        let r = unsafeBitCast(m, to: U8Fn.self)(c, sel, &err)
        return err == nil ? r : nil
    }
    private static func callBool(_ c: NSObject, _ n: String) -> Bool {
        guard let (sel, m) = imp(c, n) else { return false }
        var err: NSError?
        return unsafeBitCast(m, to: BoolFn.self)(c, sel, &err) && err == nil
    }

    private static func callSet(_ c: NSObject, _ name: String, _ v: UInt8) -> Bool {
        typealias Fn = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool
        let sel = NSSelectorFromString(name)
        guard c.responds(to: sel) else { return false }
        var err: NSError?
        return unsafeBitCast(c.method(for: sel), to: Fn.self)(c, sel, v, &err) && err == nil
    }
}
