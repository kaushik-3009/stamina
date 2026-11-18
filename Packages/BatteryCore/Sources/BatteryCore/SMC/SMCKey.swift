import Foundation

/// A four-character SMC key such as "CHTE" or "TB0T".
public struct SMCKey: Hashable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let code: UInt32

    public init(code: UInt32) { self.code = code }

    /// Returns nil unless `string` is exactly four ASCII characters.
    public init?(string: String) {
        let bytes = Array(string.utf8)
        guard bytes.count == 4, string.allSatisfy(\.isASCII) else { return nil }
        code = bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    public init(stringLiteral value: String) {
        guard let key = SMCKey(string: value) else { preconditionFailure("SMC key must be 4 ASCII chars: \(value)") }
        self = key
    }

    public var description: String { Self.fourCC(code) }

    static func fourCC(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// A raw SMC value plus its declared type (e.g. "ui8 ", "flt ", "sp78").
public struct SMCValue: Sendable, Equatable {
    public let key: SMCKey
    public let type: String
    public let bytes: [UInt8]

    public init(key: SMCKey, type: String, bytes: [UInt8]) {
        self.key = key
        self.type = type
        self.bytes = bytes
    }

    public var hex: String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// Best-effort numeric decoding. Apple Silicon SMC stores `flt` and integer
    /// types little-endian; `sp78`/`fpe2` fixed-point types are big-endian.
    public var number: Double? {
        let t = type.trimmingCharacters(in: .whitespaces)
        switch t {
        case "ui8", "si8", "flag":
            guard bytes.count >= 1 else { return nil }
            return t == "si8" ? Double(Int8(bitPattern: bytes[0])) : Double(bytes[0])
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) | UInt16(bytes[1]) << 8)
        case "si16":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(bytes[0..<4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
        case "flt":
            guard bytes.count >= 4 else { return nil }
            let bits = bytes[0..<4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
            return Double(Float(bitPattern: bits))
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        default:
            return nil
        }
    }
}
