import Foundation

/// XPC surface of the privileged helper. Deliberately narrow: the client can
/// only send a `ChargeConfig` (sanitised by the helper) and read status —
/// never "write SMC key X". Payloads are JSON so no NSSecureCoding classes.
@objc public protocol HelperXPC {
    func status(withReply reply: @escaping @Sendable (Data) -> Void)
    /// Reply is nil on success, or a UTF-8 error message.
    func apply(config: Data, withReply reply: @escaping @Sendable (String?) -> Void)
}

public enum HelperConstants {
    public static let machService = "app.getstamina.helper"
    public static let version = "0.1.0"
    public static let configURL = URL(fileURLWithPath: "/Library/Application Support/Stamina/helper-config.json")

    /// Who may talk to the helper.
    /// DEV: ad-hoc signatures carry only an identifier, which anyone can copy.
    /// RELEASE (`-DRELEASE`, set by Tools/release.sh): must be signed by our
    /// Developer ID team, which can't be forged.
    #if RELEASE
    public static let clientRequirement =
        #"anchor apple generic and certificate leaf[subject.OU] = ""# + ReleaseConfig.teamID + #"" and (identifier "app.getstamina.mac" or identifier "app.getstamina.btdiag" or identifier "app.getstamina.cli")"#
    #else
    public static let clientRequirement =
        #"identifier "app.getstamina.mac" or identifier "app.getstamina.btdiag" or identifier "app.getstamina.cli""#
    #endif

    public static func interface() -> NSXPCInterface {
        NSXPCInterface(with: HelperXPC.self)
    }
}
