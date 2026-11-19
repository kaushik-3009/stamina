import Foundation

/// Other charge-control tools that would fight us over the same SMC keys.
public struct ConflictingTool: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var advice: String
    public init(name: String, advice: String) { self.name = name; self.advice = advice }
}

public enum ConflictDetector {
    struct Known {
        let name: String
        let paths: [String]
        let advice: String
    }

    static let known: [Known] = [
        Known(name: "AlDente",
              paths: ["/Applications/AlDente.app", "/Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper"],
              advice: "Quit AlDente or turn off its charge limit — two apps controlling charging will fight."),
        Known(name: "Battery Toolkit",
              paths: ["/Applications/Battery Toolkit.app", "/Library/LaunchDaemons/me.mhaeuser.batterytoolkitd.plist",
                      "/Library/PrivilegedHelperTools/me.mhaeuser.batterytoolkitd"],
              advice: "Quit Battery Toolkit (by mhaeuser) and remove its helper from Login Items."),
        Known(name: "batt",
              paths: ["/usr/local/bin/batt", "/opt/homebrew/bin/batt", "/Library/LaunchDaemons/cc.chlc.batt.plist"],
              advice: "Run `sudo batt uninstall` or disable its limit."),
    ]

    public static func detect(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [ConflictingTool] {
        known.filter { $0.paths.contains(where: fileExists) }.map { ConflictingTool(name: $0.name, advice: $0.advice) }
    }
}
