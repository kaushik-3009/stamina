import BatteryCore
import Charts
import SwiftUI

/// Battery health day by day, with when the charge limit went on.
struct HealthTimelineCard: View {
    let points: [HealthPoint]
    let limitSince: Date?

    var body: some View {
        let sorted = points.sorted { $0.day < $1.day }
        let values = sorted.map(\.health)
        let lo = max(0, (values.min() ?? 0.8) - 0.02), hi = min(1, (values.max() ?? 1) + 0.02)
        Card("Health over time", caption: caption(sorted)) {
            Chart {
                ForEach(sorted, id: \.day) { p in
                    LineMark(x: .value("Day", p.day), y: .value("Health", p.health))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(.green)
                    PointMark(x: .value("Day", p.day), y: .value("Health", p.health))
                        .symbolSize(14).foregroundStyle(.green)
                }
                if let since = limitSince, let first = sorted.first?.day, since > first {
                    RuleMark(x: .value("Limit on", since))
                        .foregroundStyle(.teal.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("Limit on").font(.caption2).foregroundStyle(.teal)
                        }
                }
            }
            .chartYScale(domain: lo...hi)
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine()
                    AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int((d * 100).rounded()))%") } }
                }
            }
            .frame(height: 140)
        }
    }

    func caption(_ p: [HealthPoint]) -> String? {
        guard let a = p.first, let b = p.last, b.day > a.day else { return nil }
        let days = Int(b.day.timeIntervalSince(a.day) / 86_400)
        let change = (b.health - a.health) * 100
        let cycles = b.cycles - a.cycles
        let what = abs(change) < 0.5 ? "steady" : String(format: "%+.1f points", change)
        return "\(what) over \(days) days · \(cycles) cycle\(cycles == 1 ? "" : "s"). Daily readings wobble by a point or so; the trend is what counts."
    }
}

/// Every charger this Mac has used, and whether it keeps up.
struct ChargersCard: View {
    let chargers: [ChargerRecord]
    let current: String?

    var body: some View {
        Card("Chargers you've used") {
            VStack(spacing: 8) {
                ForEach(chargers) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: c.wireless ? "dot.radiowaves.up.forward" : "powerplug")
                            .foregroundStyle(c.key == current ? .green : .secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(c.label)
                                if c.key == current {
                                    Text("In use").font(.caption2.weight(.semibold)).foregroundStyle(.green)
                                }
                            }
                            Text(detail(c)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(verdict(c)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    func detail(_ c: ChargerRecord) -> String {
        let n = c.sessions == 1 ? "once" : c.sessions == 2 ? "twice" : "\(c.sessions) times"
        let when = c.key == current ? "Plugged in now" : "Last used " + c.lastSeen.formatted(.relative(presentation: .named))
        return "\(when) · used \(n) since \(c.firstSeen.formatted(.dateTime.day().month()))" + (c.peakWatts >= 1 ? String(format: " · up to %.0f W drawn", c.peakWatts) : "")
    }

    func verdict(_ c: ChargerRecord) -> String {
        guard c.peakWatts >= 1 else { return "" }
        return c.peakWatts >= Double(c.watts) * 0.9 ? "Runs at its limit" : "Keeps up"
    }
}

/// Measures this Mac's screen so the screen's share of power is its own, not a guess.
struct ScreenCalibrationCard: View {
    @State private var result = ScreenCalibration.saved
    @State private var running = false
    @State private var progress = 0.0
    @State private var failed = false

    var body: some View {
        Card("Screen power") {
            Text(summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                if running {
                    ProgressView(value: progress).frame(width: 160)
                    Text("Measuring… leave the Mac alone for 30 seconds").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(result == nil ? "Measure my screen" : "Measure again") { start() }
                    if result != nil {
                        Button("Use the estimate") { ScreenCalibration.save(nil); result = nil }.buttonStyle(.link)
                    }
                }
                Spacer()
            }
            Text(failed ? "Background work made the readings too noisy. Try again when the Mac is idle, ideally on battery."
                        : "The screen steps through a few brightness levels and returns to yours. Works best with the Mac idle.")
                .font(.caption).foregroundStyle(failed ? .orange : .secondary)
        }
    }

    var summary: String {
        guard let r = result else {
            return String(format: "Using an estimate: about %.1f W at full brightness. Measuring makes the screen's share in Overview and the brightness tips exact for this Mac.",
                          InsightEngine.displayWatts(brightness: 1, lidClosed: false))
        }
        let full = InsightEngine.displayWatts(brightness: 1, lidClosed: false)
        let half = InsightEngine.displayWatts(brightness: 0.5, lidClosed: false)
        return String(format: "Measured %@: %.1f W at full brightness, %.1f W at half.",
                      r.date.formatted(date: .abbreviated, time: .omitted), full, half)
    }

    func start() {
        running = true; failed = false; progress = 0
        Task { @MainActor in
            let r = await ScreenCalibration.run { progress = $0 }
            running = false
            if let r { ScreenCalibration.save(r); result = r } else { failed = true }
        }
    }
}
