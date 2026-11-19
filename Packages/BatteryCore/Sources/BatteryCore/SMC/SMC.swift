import CSMC
import Foundation
import IOKit

public enum SMCError: Error, CustomStringConvertible, Equatable {
    case openFailed(kern_return_t)
    case keyNotFound(SMCKey)
    case ioError(SMCKey, kern_return_t)
    case smcResult(SMCKey, UInt8)
    case notPrivileged

    public var description: String {
        switch self {
        case .openFailed(let kr): "Could not open AppleSMC (IOKit error \(String(format: "0x%x", kr)))"
        case .keyNotFound(let k): "SMC key \(k) not found on this Mac"
        case .ioError(let k, let kr): "SMC I/O error for \(k): \(String(format: "0x%x", kr))"
        case .smcResult(let k, let r): "SMC returned \(String(format: "0x%02x", r)) for \(k)"
        case .notPrivileged: "Writing SMC keys requires root (the helper)"
        }
    }
}

/// Connection to the System Management Controller.
/// Reads work unprivileged; writes need root and belong in the helper only.
/// Not thread-safe: use one instance per thread/actor.
public final class SMC {
    private var conn: io_connect_t = 0

    public init() throws {
        let kr = csmc_open(&conn)
        guard kr == KERN_SUCCESS else { throw SMCError.openFailed(kr) }
    }

    deinit { csmc_close(conn) }

    static let resultKeyNotFound: UInt8 = 0x84

    public func read(_ key: SMCKey) throws -> SMCValue {
        var buf = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        var type: UInt32 = 0
        var result: UInt8 = 0
        let kr = buf.withUnsafeMutableBufferPointer {
            csmc_read(conn, key.code, $0.baseAddress, &size, &type, &result)
        }
        if result == Self.resultKeyNotFound { throw SMCError.keyNotFound(key) }
        guard kr == KERN_SUCCESS else { throw SMCError.ioError(key, kr) }
        guard result == 0 else { throw SMCError.smcResult(key, result) }
        return SMCValue(key: key, type: SMCKey.fourCC(type), bytes: Array(buf.prefix(Int(size))))
    }

    /// Returns nil if the key doesn't exist, rather than throwing.
    public func readIfPresent(_ key: SMCKey) -> SMCValue? {
        try? read(key)
    }

    public func write(_ key: SMCKey, bytes: [UInt8]) throws {
        guard geteuid() == 0 else { throw SMCError.notPrivileged }
        var result: UInt8 = 0
        let kr = csmc_write(conn, key.code, bytes, UInt32(bytes.count), &result)
        if result == Self.resultKeyNotFound { throw SMCError.keyNotFound(key) }
        guard kr == KERN_SUCCESS else { throw SMCError.ioError(key, kr) }
        guard result == 0 else { throw SMCError.smcResult(key, result) }
    }

    /// Remembers `original` and writes it back if the process gets SIGINT/SIGTERM/SIGHUP/SIGQUIT.
    /// Only one key can be armed at a time. Pair with `SMC.restoreArmed()` on the normal path.
    public func armRestore(_ original: SMCValue) {
        original.bytes.withUnsafeBufferPointer {
            csmc_arm_restore(conn, original.key.code, $0.baseAddress, UInt32($0.count))
        }
    }

    /// Writes back the armed original (if any). Returns true on success.
    @discardableResult
    public static func restoreArmed() -> Bool {
        csmc_restore_now() == 0
    }

    public func keyCount() throws -> Int {
        var count: UInt32 = 0
        let kr = csmc_key_count(conn, &count)
        guard kr == KERN_SUCCESS else { throw SMCError.ioError("#KEY", kr) }
        return Int(count)
    }

    /// Enumerates all keys. Takes ~100 ms on Apple Silicon (thousands of keys); diagnostics only.
    public func allKeys() throws -> [SMCKey] {
        let count = try keyCount()
        var keys: [SMCKey] = []
        keys.reserveCapacity(count)
        for i in 0..<count {
            var code: UInt32 = 0
            var result: UInt8 = 0
            if csmc_key_at_index(conn, UInt32(i), &code, &result) == KERN_SUCCESS, result == 0 {
                keys.append(SMCKey(code: code))
            }
        }
        return keys
    }
}
