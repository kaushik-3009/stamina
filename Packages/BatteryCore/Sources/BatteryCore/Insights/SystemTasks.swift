import Foundation

/// macOS background processes people see in energy lists, in plain words.
public enum SystemTasks {
    public struct Task: Sendable, Equatable {
        public var name: String       // what to call it
        public var why: String        // what it does and whether to worry
    }

    static let known: [String: Task] = {
        let spotlight = Task(name: "Spotlight indexing",
                             why: "It catalogues new and changed files so search stays fast, and settles once it catches up.")
        let photos = Task(name: "Photos analysis",
                          why: "Photos scans new pictures for faces, text and scenes. It works hardest on the charger, so plugging in lets it finish.")
        let icloud = Task(name: "iCloud sync",
                          why: "Files, Photos or Drive are uploading or downloading. It calms down once everything is in sync.")
        let backup = Task(name: "Time Machine",
                          why: "A backup is running. Backups on battery are slower and cost more than on the charger.")
        let update = Task(name: "Software Update",
                          why: "macOS is downloading or preparing an update.")
        var m: [String: Task] = [:]
        for p in ["mds", "mds_stores", "mdworker", "mdworker_shared", "mdsync", "corespotlightd", "spotlightknowledged"] { m[p] = spotlight }
        for p in ["mediaanalysisd", "photoanalysisd", "photolibraryd", "mediaanalysisd-access"] { m[p] = photos }
        for p in ["bird", "cloudd", "fileproviderd", "nsurlsessiond", "cloudphotod"] { m[p] = icloud }
        for p in ["backupd", "backupd-helper"] { m[p] = backup }
        for p in ["softwareupdated", "softwareupdate", "com.apple.MobileSoftwareUpdate.UpdateBrainService"] { m[p] = update }
        m["WindowServer"] = Task(name: "Screen drawing (WindowServer)",
                                 why: "Draws everything on screen. Animations, many windows and external displays raise it.")
        m["kernel_task"] = Task(name: "macOS itself",
                                why: "Usually keeping the Mac cool or handling hardware. High values often mean the Mac is warm.")
        return m
    }()

    public static func lookup(_ process: String) -> Task? {
        if let t = known[process] { return t }
        return process.hasPrefix("mdworker") ? known["mdworker"] : nil
    }

    /// The name to show for a process.
    public static func displayName(_ process: String) -> String { lookup(process)?.name ?? process }
}
