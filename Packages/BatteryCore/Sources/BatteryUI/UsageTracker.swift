import AppKit
import BatteryCore

/// Small bits of history the minute samples don't cover: which app is in
/// front (for cost per hour of use), when the Mac comes off the charger (for
/// learned top-ups) and which chargers it has used.
@MainActor
final class UsageTracker {
    private var lastTick: Date?
    private var focus: [String: Double] = [:]
    private var focusFlushed = Date()
    private var wasPlugged: Bool?
    private var charger: (record: ChargerRecord, peak: Double, saved: Date)?

    func tick(battery: BatterySnapshot?, adapterWatts: Double?, store: HistoryStore, now: Date = Date()) {
        trackFocus(store: store, now: now)
        guard let b = battery else { return }
        let plugged = b.externalConnected
        if let was = wasPlugged, was, !plugged { try? store.recordUnplug(at: now, percent: b.percent) }
        trackCharger(b, adapterWatts: adapterWatts, newSession: wasPlugged == false && plugged, store: store, now: now)
        if !plugged { charger = nil }
        wasPlugged = plugged
    }

    // MARK: Focus

    private func trackFocus(store: HistoryStore, now: Date) {
        defer { lastTick = now }
        guard let last = lastTick else { return }
        let dt = now.timeIntervalSince(last)
        // A long gap is sleep or a stalled timer, not use.
        guard dt > 0, dt <= 3 * LiveModel.backgroundInterval, !Self.screenLocked,
              let app = NSWorkspace.shared.frontmostApplication, let name = Self.appName(app) else { return }
        focus[name, default: 0] += dt
        if now.timeIntervalSince(focusFlushed) >= 300 || Calendar.current.component(.hour, from: now)
            != Calendar.current.component(.hour, from: focusFlushed) {
            flush(store: store, at: focusFlushed)
            focusFlushed = now
        }
    }

    private func flush(store: HistoryStore, at time: Date) {
        for (app, sec) in focus where sec >= 1 { try? store.addFocus(app: app, seconds: Int(sec.rounded()), at: time) }
        focus = [:]
    }

    /// Same naming as the energy sampler: the bundle's file name.
    static func appName(_ app: NSRunningApplication) -> String? {
        if let url = app.bundleURL, url.pathExtension == "app" { return url.deletingPathExtension().lastPathComponent }
        return app.localizedName
    }

    static var screenLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    // MARK: Chargers

    private func trackCharger(_ b: BatterySnapshot, adapterWatts: Double?, newSession: Bool, store: HistoryStore, now: Date) {
        guard b.externalConnected, let a = b.adapter, var rec = ChargerRecord.from(a, peak: adapterWatts) else { return }
        let peak = max(charger?.record.key == rec.key ? charger!.peak : 0, adapterWatts ?? 0)
        let changed = charger?.record.key != rec.key
        // Write on plug-in, a new charger, or every 10 minutes to keep the peak and last-seen fresh.
        guard newSession || changed || now.timeIntervalSince(charger!.saved) >= 600 else {
            charger?.peak = peak
            return
        }
        rec.peakWatts = peak
        try? store.recordCharger(rec, newSession: newSession, at: now)
        charger = (rec, peak, now)
    }
}
