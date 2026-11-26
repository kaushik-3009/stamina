import CoreGraphics
import Foundation

/// Measures how much power this Mac's built-in screen draws at each
/// brightness: steps through a few levels, reads the Mac's total power at each
/// and fits `watts = floor + slope × brightness²`. Only the slope is
/// measurable (the floor hides in idle power), and it replaces the generic one.
public enum ScreenCalibration {
    public struct Result: Codable, Sendable, Equatable {
        public var slope: Double          // watts from 0 to full brightness
        public var fit: Double            // R², 0–1
        public var model: String
        public var date: Date
    }

    /// Levels visited, interleaved so a drift in background load cancels out.
    static let levels: [Double] = [1.0, 0.15, 0.7, 0.4, 0.15, 1.0, 0.4, 0.7]

    /// Fits slope and R² for (brightness, watts) points.
    public static func fit(_ points: [(Double, Double)]) -> (slope: Double, intercept: Double, r2: Double)? {
        guard points.count >= 4 else { return nil }
        let xs = points.map { $0.0 * $0.0 }, ys = points.map(\.1)
        let n = Double(points.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = zip(xs, xs).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - mx) }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx, intercept = my - slope * mx
        let ssTot = ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let ssRes = zip(xs, ys).reduce(0) { $0 + pow($1.1 - (intercept + slope * $1.0), 2) }
        return (slope, intercept, ssTot > 0 ? 1 - ssRes / ssTot : 0)
    }

    /// Runs the sweep (about 30 s). Restores the brightness afterwards.
    /// Returns nil when there's no built-in screen, it's closed, or the
    /// readings were too noisy to trust.
    @MainActor
    public static func run(progress: @escaping @MainActor (Double) -> Void = { _ in }) async -> Result? {
        guard let display = SystemStateReader.activeDisplays().builtIn,
              let original = SystemStateReader.brightness(display),
              let smc = try? SMC() else { return nil }
        defer { _ = SystemStateReader.setBrightness(display, original) }
        var points: [(Double, Double)] = []
        for (n, level) in levels.enumerated() {
            guard SystemStateReader.setBrightness(display, level) else { return nil }
            try? await Task.sleep(for: .milliseconds(1500))   // backlight and power reading settle
            var reads: [Double] = []
            for _ in 0..<6 {
                if let w = smc.readIfPresent("PSTR")?.number { reads.append(w) }
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard !reads.isEmpty else { return nil }
            points.append((level, reads.sorted()[reads.count / 2]))
            progress(Double(n + 1) / Double(levels.count))
        }
        guard let f = fit(points), f.r2 >= 0.7, (1...25).contains(f.slope) else { return nil }
        return Result(slope: f.slope, fit: f.r2, model: hardwareModel, date: Date())
    }

    public static var hardwareModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    // MARK: Saved result

    private static let key = "screenCalibration"

    public static var saved: Result? {
        guard let d = UserDefaults.standard.data(forKey: key),
              let r = try? JSONDecoder().decode(Result.self, from: d), r.model == hardwareModel else { return nil }
        return r
    }

    public static func save(_ r: Result?) {
        if let r, let d = try? JSONEncoder().encode(r) { UserDefaults.standard.set(d, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
        InsightEngine.displaySlope = r?.slope ?? InsightEngine.defaultDisplaySlope
    }

    /// Applies a saved measurement at launch.
    public static func load() { InsightEngine.displaySlope = saved?.slope ?? InsightEngine.defaultDisplaySlope }
}
