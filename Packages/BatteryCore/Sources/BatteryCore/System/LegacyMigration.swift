import Foundation

/// One-time move from pre-release identities ("Battery Toolkit", "Joulie") to
/// Stamina: app data folder and preferences. Safe to call on every launch.
public enum LegacyMigration {
    static let old: [(folder: String, bundleID: String)] = [
        ("Joulie", "app.joulie.mac"),
        ("BatteryToolkit", "dev.batterytoolkit.app"),
    ]
    static let doneKey = "migratedLegacyV2"

    public static func run(defaults: UserDefaults = .standard, fm: FileManager = .default) {
        guard !defaults.bool(forKey: doneKey) else { return }
        let support = URL.applicationSupportDirectory
        let new = support.appending(path: "Stamina")
        for o in old {
            let src = support.appending(path: o.folder)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: new.path) {
                try? fm.moveItem(at: src, to: new)
            }
            if let prefs = UserDefaults(suiteName: o.bundleID)?.persistentDomain(forName: o.bundleID) {
                for (k, v) in prefs where defaults.object(forKey: k) == nil { defaults.set(v, forKey: k) }
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
