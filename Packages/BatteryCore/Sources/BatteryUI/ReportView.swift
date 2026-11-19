import BatteryCore
import Charts
import SwiftUI

/// The Battery Report window: two weeks of usage and charging patterns.
public struct ReportView: View {
    let state: DashboardState
    let isPro: Bool
    let openPro: () -> Void

    public init(state: DashboardState, isPro: Bool, openPro: @escaping () -> Void = {}) {
        self.state = state; self.isPro = isPro; self.openPro = openPro
    }

    public var body: some View {
        ScrollView {
            ReportContent(state: state, isPro: isPro, openPro: openPro)
        }
        .frame(minWidth: 640, idealWidth: 700, minHeight: 600, idealHeight: 820)
        .background(.background)
        .bringsWindowForward()
    }
}

/// Everything inside the scroll view (separate so previews can render it).
public struct ReportContent: View {
    let state: DashboardState
    let isPro: Bool
    let openPro: () -> Void

    public init(state: DashboardState, isPro: Bool, openPro: @escaping () -> Void = {}) {
        self.state = state; self.isPro = isPro; self.openPro = openPro
    }

    var r: BatteryReport? { state.report }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let r {
                SummaryCards(r: r, health: state.battery?.health)
                if isPro {
                    let notes = state.insights.filter { $0.id.hasPrefix("habit") || $0.id == "background" }
                    if !notes.isEmpty { Card("What Stamina noticed") { InsightList(insights: notes) } }
                    Card("When you use the battery", caption: heatmapCaption(r)) { Heatmap(r: r) }
                    Card("Charging habits", caption: chargingCaption(r)) { ChargingHabits(r: r) }
                    if !r.chargeSessions.isEmpty {
                        Card("Recent charges") { ChargeSessionList(sessions: r.chargeSessions) }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        Card("Where the energy goes") { EnergyShare(r: r) }
                        Card("Battery use per day", caption: "Energy drawn from the battery (Wh).") { DailyUse(r: r) }
                    }
                    Card("Battery health", caption: healthCaption) { HealthTrend(r: r, forecast: state.healthForecast) }
                } else {
                    Upsell(openPro: openPro)
                }
            } else {
                Card("Collecting data") {
                    Text("The report fills in as Stamina runs. Check back after a day of normal use.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
    }

    var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Battery Report").font(.largeTitle.weight(.bold))
                Text(r.map { "Last \(min(14, max(1, Int($0.days.rounded())))) days · everything stays on this Mac" }
                     ?? "Everything stays on this Mac")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    func heatmapCaption(_ r: BatteryReport) -> String {
        guard let h = r.heaviestSlot else { return "Average power drawn from the battery, by hour of the week." }
        return "Darker = more power. \(h.label) is your heaviest time (\(Format.watts(h.watts)))."
    }

    func chargingCaption(_ r: BatteryReport) -> String {
        var parts: [String] = []
        if r.highChargeHoursPerWeek >= 1 { parts.append("At full charge about \(Int(r.highChargeHoursPerWeek.rounded())) h a week") }
        parts.append(r.deepDischargeDays == 0 ? "never dropped below 20%" : "below 20% on \(r.deepDischargeDays) day\(r.deepDischargeDays == 1 ? "" : "s")")
        return parts.joined(separator: " · ").capitalizedFirst + "."
    }

    var healthCaption: String {
        guard let f = state.healthForecast else { return "Maximum capacity compared with new." }
        if let d = f.date80 { return "At this rate it reaches 80% around \(d.formatted(.dateTime.month(.wide).year()))." }
        return f.basis
    }
}

// MARK: - Pieces

struct Card<Content: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder let content: Content

    init(_ title: String, caption: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.caption = caption; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.35)))
    }
}

struct SummaryCards: View {
    let r: BatteryReport
    let health: Double?

    var body: some View {
        HStack(spacing: 10) {
            stat("On battery", Format.hours(Int((r.batteryHoursPerDay * 60).rounded())), "a day", "clock")
            stat("Typical drain", Format.watts(r.avgDrainWatts), "while unplugged", "bolt")
            stat("A full charge lasts", r.hoursPerCharge.map { Format.hours(Int(($0 * 60).rounded())) } ?? "—", "at that rate", "battery.100percent")
            stat("Cycles", r.cyclesPerWeek.map { String(format: "%.1f", $0) } ?? "—", "per week", "arrow.triangle.2.circlepath")
            stat("Health", Format.percent(health), "of original", "heart")
        }
    }

    func stat(_ title: String, _ value: String, _ unit: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(unit).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.35)))
    }
}

struct Heatmap: View {
    let r: BatteryReport
    static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    var body: some View {
        let maxW = max(r.heatmap.compactMap { $0 }.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<7, id: \.self) { d in
                HStack(spacing: 3) {
                    Text(Self.days[d]).font(.caption2).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { h in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(cellColor(r.heatmap[d * 24 + h], maxW))
                            .frame(maxWidth: .infinity).frame(height: 16)
                    }
                }
            }
            HStack(spacing: 3) {
                Color.clear.frame(width: 30, height: 1)
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? BatteryReportFormat.hour(h) : "")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    func cellColor(_ w: Double?, _ maxW: Double) -> Color {
        guard let w else { return Color.primary.opacity(0.05) }
        return Color.orange.opacity(0.18 + 0.82 * min(1, w / maxW))
    }
}

enum BatteryReportFormat {
    static func hour(_ h: Int) -> String { h == 0 ? "12 AM" : h == 12 ? "12 PM" : h < 12 ? "\(h) AM" : "\(h - 12) PM" }
}

struct ChargingHabits: View {
    let r: BatteryReport
    var body: some View {
        Chart {
            ForEach(0..<24, id: \.self) { h in
                BarMark(x: .value("Hour", h), y: .value("Share", r.batteryByHour[h] * 100))
                    .foregroundStyle(by: .value("State", "On battery"))
                BarMark(x: .value("Hour", h), y: .value("Share", r.chargingByHour[h] * 100))
                    .foregroundStyle(by: .value("State", "Charging"))
            }
        }
        .chartForegroundStyleScale(["On battery": Color.orange.opacity(0.75), "Charging": Color.green.opacity(0.8)])
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 23]) { v in
                AxisValueLabel { Text(v.as(Int.self).map { BatteryReportFormat.hour($0) } ?? "") }
            }
        }
        .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
        .chartLegend(position: .top, alignment: .leading)
        .frame(height: 140)
    }
}

struct ChargeSessionList: View {
    let sessions: [ChargeSession]
    var body: some View {
        VStack(spacing: 6) {
            ForEach(sessions, id: \.start) { s in
                HStack(spacing: 10) {
                    Text(s.start.formatted(.dateTime.weekday(.abbreviated).hour()))
                        .frame(width: 90, alignment: .leading).foregroundStyle(.secondary)
                    Canvas { ctx, size in
                        let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                        ctx.fill(track, with: .color(.primary.opacity(0.06)))
                        let x0 = size.width * Double(s.from) / 100, x1 = size.width * Double(s.to) / 100
                        let bar = Path(roundedRect: CGRect(x: x0, y: 0, width: max(size.height, x1 - x0), height: size.height),
                                       cornerRadius: size.height / 2)
                        ctx.fill(bar, with: .color(.green.opacity(0.75)))
                    }
                    .frame(height: 6)
                    Text("\(s.from)% → \(s.to)%").monospacedDigit().frame(width: 90, alignment: .trailing)
                    Text(Format.hours(s.minutes)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .trailing)
                }
                .font(.callout)
            }
        }
    }
}

struct EnergyShare: View {
    let r: BatteryReport
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = r.displayShare {
                row(icon: "sun.max.fill", color: .yellow, name: "Screen", share: s,
                    note: r.avgBrightnessOnBattery.map { "avg \(Int(($0 * 100).rounded()))% brightness" })
                Divider()
            }
            if r.topApps.isEmpty {
                Text("Apps appear after a few hours of use.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(r.topApps.prefix(5), id: \.name) { a in
                row(icon: nil, color: .orange, name: a.name, share: a.share, note: nil, app: true)
            }
            if !r.topApps.isEmpty {
                Text("App shares are of energy measured for apps.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    func row(icon: String?, color: Color, name: String, share: Double, note: String?, app: Bool = false) -> some View {
        HStack(spacing: 8) {
            if app { AppIcon(path: LiveModel.bundleGuess(name)) }
            else if let icon { Image(systemName: icon).foregroundStyle(color).frame(width: 20) }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(name).lineLimit(1)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Text("\(Int((share * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
                Capsule().fill(Color.primary.opacity(0.06)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color.opacity(0.7)).frame(height: 4)
                            .scaleEffect(x: max(0.01, min(1, share)), anchor: .leading)
                    }
            }
        }
    }
}

struct DailyUse: View {
    let r: BatteryReport
    var body: some View {
        Chart {
            ForEach(r.dailyBatteryWh.suffix(14), id: \.day) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Wh", d.wh))
                    .foregroundStyle(Color.orange.opacity(0.75))
                    .cornerRadius(3)
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 3)) { AxisValueLabel(format: .dateTime.weekday(.abbreviated)) } }
        .frame(height: 150)
    }
}

struct HealthTrend: View {
    let r: BatteryReport
    let forecast: HealthForecast?
    var body: some View {
        if r.health.count < 2 {
            Text("Health is recorded once a day; the trend appears after a few days.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(r.health, id: \.day) { p in
                    LineMark(x: .value("Day", p.day), y: .value("Health", p.health * 100))
                        .foregroundStyle(.green)
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("80%", 80)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .chartYScale(domain: 70...100)
            .frame(height: 120)
        }
    }
}

struct Upsell: View {
    let openPro: () -> Void
    var body: some View {
        Card("See your patterns with Stamina Pro") {
            VStack(alignment: .leading, spacing: 8) {
                Label("A weekly map of when your battery drains fastest", systemImage: "square.grid.3x3.fill")
                Label("Charging habits that wear the battery, and how to fix them", systemImage: "bolt.batteryblock")
                Label("Where the energy goes: screen vs each app", systemImage: "chart.pie")
                Label("Battery health trend and forecast", systemImage: "heart.text.square")
                Button("Unlock Pro…", action: openPro).padding(.top, 4)
            }
            .font(.callout)
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
