import AppKit
import Charts
import StaminaShared
import SwiftUI
import WidgetKit

// Desktop / Notification Center widgets. Sandboxed; reads the snapshot the
// menu bar app writes and projects the percentage forward between updates.

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let percent: Int
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), snapshot: .placeholder, percent: WidgetSnapshot.placeholder.percent)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let s = context.isPreview ? .placeholder : WidgetSnapshot.load() ?? .placeholder
        completion(Entry(date: Date(), snapshot: s, percent: s.percent))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        guard let s = WidgetSnapshot.load() else {
            completion(Timeline(entries: [Entry(date: now, snapshot: nil, percent: 0)], policy: .after(now.addingTimeInterval(1800))))
            return
        }
        // The app reloads us on real changes; in between, step the estimate every 5 min for an hour.
        let entries = (0..<12).map { i -> Entry in
            let d = now.addingTimeInterval(Double(i) * 300)
            return Entry(date: d, snapshot: s, percent: s.projectedPercent(at: d))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Presentation

extension WidgetSnapshot {
    var tint: Color {
        switch mode {
        case .charging, .full: .green
        case .held, .sailing: .blue
        case .onBattery: percent <= 10 ? .red : percent <= 20 ? .orange : .primary
        }
    }

    var symbol: String {
        switch mode {
        case .charging: "bolt.fill"
        case .held, .sailing: "pause.fill"
        case .full: "checkmark"
        case .onBattery:
            switch percent {
            case ..<13: "battery.0percent"
            case ..<38: "battery.25percent"
            case ..<63: "battery.50percent"
            case ..<88: "battery.75percent"
            default: "battery.100percent"
            }
        }
    }

    var modeTitle: String {
        switch mode {
        case .onBattery: "On battery"
        case .charging: "Charging"
        case .held: limit < 100 ? "On charger at \(limit)%" : "Not charging"
        case .sailing: "Paused at limit"
        case .full: "Charged"
        }
    }

    /// The most useful second line for the current mode.
    var timeLine: String {
        switch mode {
        case .onBattery: minutesLeft.map { "\(Self.duration($0)) left" } ?? "Estimating…"
        case .charging: minutesLeft.map { limit < 100 ? "\(limit)% in \(Self.duration($0))" : "Full in \(Self.duration($0))" } ?? "Estimating…"
        case .held: limit < 100 ? "Battery resting" : "On power adapter"
        case .sailing, .full: "On power adapter"
        }
    }

    var stale: Bool { Date().timeIntervalSince(updated) > 2 * 3600 }

    static func duration(_ m: Int) -> String {
        m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "—" }
        return w < 10 ? String(format: "%.1f W", w) : String(format: "%.0f W", w)
    }
}

// MARK: - Pieces

struct ModeLabel: View {
    let s: WidgetSnapshot
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: s.symbol).font(.caption2.weight(.bold))
            Text(s.modeTitle).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(s.mode == .onBattery && s.percent > 20 ? AnyShapeStyle(.secondary) : AnyShapeStyle(s.tint))
    }
}

struct BigPercent: View {
    let percent: Int
    var size: CGFloat = 40
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text("\(percent)").font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            Text("%").font(.system(size: size * 0.5, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
        }
        .contentTransition(.numericText(value: Double(percent)))
    }
}

struct LevelBar: View {
    let percent: Int
    let limit: Int
    let tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint == .primary ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(tint.gradient))
                    .frame(width: max(5, g.size.width * CGFloat(percent) / 100))
                if limit < 100 {
                    Capsule().fill(.secondary).frame(width: 2, height: g.size.height + 4)
                        .offset(x: g.size.width * CGFloat(limit) / 100 - 1)
                }
            }
        }
        .frame(height: 6)
    }
}

struct AppIconImage: View {
    let file: String?
    var body: some View {
        if let file, let img = NSImage(contentsOf: WidgetSnapshot.iconURL(file)) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: 16, height: 16)
        } else {
            Image(systemName: "app.dashed").font(.system(size: 13)).foregroundStyle(.tertiary).frame(width: 16, height: 16)
        }
    }
}

struct AppRows: View {
    let apps: [WidgetSnapshot.App]
    let limit: Int
    var body: some View {
        let top = Array(apps.prefix(limit))
        let maxW = max(top.map(\.watts).max() ?? 0, 0.01)
        VStack(alignment: .leading, spacing: 6) {
            if top.isEmpty {
                Text("Nothing using much power").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(top, id: \.name) { app in
                HStack(spacing: 7) {
                    AppIconImage(file: app.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(app.name).font(.caption).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(WidgetSnapshot.watts(app.watts)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        }
                        GeometryReader { g in
                            Capsule().fill(.orange.opacity(0.65)).frame(width: max(3, g.size.width * app.watts / maxW))
                        }
                        .frame(height: 3)
                    }
                }
            }
        }
    }
}

/// "This week": hours held below full on the charger and battery used.
struct WeekRow: View {
    let w: WidgetSnapshot.Week
    var body: some View {
        HStack(spacing: 10) {
            Text("This week").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            if w.heldHours >= 1 { Stat(icon: "powerplug.fill", text: "\(Int(w.heldHours.rounded())) h held") }
            if let c = w.charges, c >= 0.1 {
                Stat(icon: "battery.75percent", text: c >= 1.5 ? String(format: "%.1f charges", c) : "\(Int((c * 100).rounded()))% used")
            } else if let wh = w.macWh {
                Stat(icon: "bolt", text: "\(Int(wh.rounded())) Wh")
            }
            if let a = w.topApp { Stat(icon: "app", text: a) }
        }
    }
}

struct Stat: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.caption2)
            Text(text).font(.caption2).monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

struct StatsRow: View {
    let s: WidgetSnapshot
    var body: some View {
        HStack(spacing: 10) {
            if let h = s.health { Stat(icon: "heart.fill", text: "\(Int((h * 100).rounded()))%") }
            if let c = s.cycles { Stat(icon: "arrow.triangle.2.circlepath", text: "\(c)") }
            if let t = s.temperature { Stat(icon: "thermometer.medium", text: "\(Int(t.rounded()))°") }
            Stat(icon: "bolt", text: WidgetSnapshot.watts(s.watts))
        }
    }
}

struct HistoryChart: View {
    let s: WidgetSnapshot
    var body: some View {
        let pts = s.history ?? []
        if pts.count < 2 {
            Text("History fills in over the day").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(pts, id: \.t) { p in
                    AreaMark(x: .value("Time", p.t), y: .value("%", p.p))
                        .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .green.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", p.t), y: .value("%", p.p))
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                if s.limit < 100 {
                    RuleMark(y: .value("Limit", s.limit))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine() } }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { AxisValueLabel(format: .dateTime.hour()) } }
        }
    }
}

// MARK: - Families

struct SmallView: View {
    let entry: Entry
    let s: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModeLabel(s: s)
            Spacer(minLength: 0)
            BigPercent(percent: entry.percent)
            LevelBar(percent: entry.percent, limit: s.limit, tint: s.tint).padding(.vertical, 6)
            Text(s.timeLine).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            Text("Using \(WidgetSnapshot.watts(s.watts))").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct MediumView: View {
    let entry: Entry
    let s: WidgetSnapshot
    var body: some View {
        HStack(spacing: 16) {
            SmallView(entry: entry, s: s).frame(width: 128)
            VStack(alignment: .leading, spacing: 7) {
                Text("Using power").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                AppRows(apps: s.topApps, limit: s.week == nil ? 3 : 2)
                Spacer(minLength: 0)
                if let w = s.week { WeekRow(w: w) } else { StatsRow(s: s) }
            }
        }
    }
}

struct LargeView: View {
    let entry: Entry
    let s: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    ModeLabel(s: s)
                    BigPercent(percent: entry.percent, size: 44)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(s.timeLine).font(.callout.weight(.semibold))
                    Text("Using \(WidgetSnapshot.watts(s.watts))").font(.caption).foregroundStyle(.secondary)
                    if s.mode != .onBattery, let a = s.adapterWatts {
                        Text("Charger \(WidgetSnapshot.watts(a))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            LevelBar(percent: entry.percent, limit: s.limit, tint: s.tint)
            HistoryChart(s: s).frame(height: 78)
            if let i = s.insight {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill").font(.caption).foregroundStyle(.orange)
                    Text(i).font(.caption).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(.orange.opacity(0.1)))
            }
            Text("Using power").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            AppRows(apps: s.topApps, limit: (s.insight == nil ? 5 : 4) - (s.week == nil ? 0 : 1))
            Spacer(minLength: 0)
            if let w = s.week { WeekRow(w: w) }
            StatsRow(s: s)
        }
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "battery.100percent.bolt").font(.title2).foregroundStyle(.green)
            Text("Open Stamina to start").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StaminaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                switch family {
                case .systemLarge: LargeView(entry: entry, s: s)
                case .systemMedium: MediumView(entry: entry, s: s)
                default: SmallView(entry: entry, s: s)
                }
                // An old snapshot means the app isn't running.
            } else {
                EmptyStateView()
            }
        }
        .opacity(entry.snapshot?.stale == true ? 0.5 : 1)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.getstamina.battery", provider: Provider()) { entry in
            StaminaWidgetView(entry: entry)
        }
        .configurationDisplayName("Battery")
        .description("Charge, time left, what's using power and today's history.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct StaminaWidgets: WidgetBundle {
    var body: some Widget {
        BatteryWidget()
        if #available(macOS 26.0, *) {
            ChargeLimitControl()
            ChargeFullControl()
            OpenStaminaControl()
        }
    }
}
