import Foundation
import ObjectiveC

/// The built-in keyboard backlight, through CoreBrightness's
/// KeyboardBrightnessClient (private; the same client Control Centre uses).
/// Works as a normal user. Every call degrades to nil/no-op if the class or a
/// method is missing, so a future macOS can't crash the app.
public final class KeyboardBacklight: @unchecked Sendable {
    public static let shared = KeyboardBacklight()

    public struct State: Sendable, Equatable {
        public var brightness: Double      // 0–1
        public var auto: Bool              // adjusts to ambient light
        public var idleDimSeconds: Double  // 0 = never
        public var suppressed: Bool        // off because the room is bright or the lid is closed
        public init(brightness: Double, auto: Bool, idleDimSeconds: Double, suppressed: Bool) {
            self.brightness = brightness; self.auto = auto
            self.idleDimSeconds = idleDimSeconds; self.suppressed = suppressed
        }
        /// Rough draw of an Apple silicon MacBook keyboard backlight.
        public var watts: Double { suppressed ? 0 : 0.5 * brightness }
    }

    private let lock = NSLock()
    private var client: NSObject?
    private var cls: AnyClass?
    private var keyboard: UInt64?

    private init() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let c = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return }
        cls = c
        client = c.init()
        let ids = client?.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber]
        keyboard = ids?.first?.uint64Value
    }

    public var isAvailable: Bool { client != nil && keyboard != nil }

    public func read() -> State? {
        lock.lock(); defer { lock.unlock() }
        guard let b: Float = call("brightnessForKeyboard:") else { return nil }
        return State(brightness: Double(b),
                     auto: call("isAutoBrightnessEnabledForKeyboard:") ?? false,
                     idleDimSeconds: call("idleDimTimeForKeyboard:") ?? 0,
                     suppressed: call("isBacklightSuppressedOnKeyboard:") ?? false)
    }

    public func setBrightness(_ v: Double) {
        lock.lock(); defer { lock.unlock() }
        typealias Fn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        guard let (obj, sel, imp, id) = method("setBrightness:forKeyboard:", types: "B@:fQ") else { return }
        _ = unsafeBitCast(imp, to: Fn.self)(obj, sel, Float(max(0, min(1, v))), id)
    }

    public func setIdleDim(seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        typealias Fn = @convention(c) (AnyObject, Selector, Double, UInt64) -> Bool
        guard let (obj, sel, imp, id) = method("setIdleDimTime:forKeyboard:", types: "B@:dQ") else { return }
        _ = unsafeBitCast(imp, to: Fn.self)(obj, sel, max(0, seconds), id)
    }

    // MARK: Runtime plumbing

    /// Looks a method up and checks its Objective-C type signature (offsets
    /// stripped) so a changed signature in a future macOS is skipped, not called.
    private func method(_ name: String, types: String) -> (AnyObject, Selector, IMP, UInt64)? {
        guard let client, let cls, let keyboard else { return nil }
        let sel = NSSelectorFromString(name)
        guard let m = class_getInstanceMethod(cls, sel), let enc = method_getTypeEncoding(m),
              String(cString: enc).filter({ !$0.isNumber }) == types else { return nil }
        return (client, sel, method_getImplementation(m), keyboard)
    }

    private func call(_ name: String) -> Float? {
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        guard let (o, s, i, id) = method(name, types: "f@:Q") else { return nil }
        return unsafeBitCast(i, to: Fn.self)(o, s, id)
    }

    private func call(_ name: String) -> Bool? {
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Bool
        guard let (o, s, i, id) = method(name, types: "B@:Q") else { return nil }
        return unsafeBitCast(i, to: Fn.self)(o, s, id)
    }

    private func call(_ name: String) -> Double? {
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Double
        guard let (o, s, i, id) = method(name, types: "d@:Q") else { return nil }
        return unsafeBitCast(i, to: Fn.self)(o, s, id)
    }
}
