import AppKit
import BatteryCore
import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Accessories

/// One line of accessory batteries for the popover.
struct DeviceStrip: View {
    let devices: [DeviceBattery]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(devices.prefix(4)) { d in
                HStack(spacing: 5) {
                    Image(systemName: d.symbol).font(.caption).foregroundStyle(.secondary)
                    Text(d.parts.isEmpty ? "\(d.percent)%" : d.parts.map { "\($0.label.prefix(1)) \($0.percent)" }.joined(separator: " "))
                        .font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(d.percent <= 15 ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                }
                .help(d.name)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Accessory batteries, one row each, for the window.
struct DevicesCard: View {
    let devices: [DeviceBattery]

    var body: some View {
        Card("Accessories") {
            ForEach(devices) { d in
                HStack(spacing: 10) {
                    Image(systemName: d.symbol).frame(width: 22).foregroundStyle(.secondary)
                    Text(d.name).lineLimit(1)
                    Spacer()
                    if d.parts.isEmpty {
                        LevelPill(percent: d.percent)
                    } else {
                        ForEach(d.parts, id: \.label) { p in
                            HStack(spacing: 4) {
                                Text(p.label).font(.caption).foregroundStyle(.secondary)
                                LevelPill(percent: p.percent)
                            }
                        }
                    }
                }
                .font(.callout)
            }
        }
    }
}

struct LevelPill: View {
    let percent: Int
    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color).frame(width: max(3, g.size.width * CGFloat(percent) / 100))
                }
            }
            .frame(width: 34, height: 5)
            Text("\(percent)%").monospacedDigit().frame(width: 38, alignment: .trailing)
        }
    }
    var color: Color { percent <= 15 ? .red : percent <= 30 ? .orange : .green }
}

// MARK: - Charger check

struct ChargerCheckView: View {
    let check: ChargerCheck

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title).font(.callout.weight(.semibold))
                Text(check.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.09)))
    }

    var icon: String {
        switch check.verdict {
        case .good: "checkmark.circle.fill"
        case .cantKeepUp: "exclamationmark.triangle.fill"
        case .cableLimit: "cable.connector"
        case .slow, .phoneCharger, .notPD: "tortoise.fill"
        }
    }
    var tint: Color {
        switch check.verdict {
        case .good: .green
        case .cantKeepUp: .red
        default: .orange
        }
    }
}

// MARK: - App detail

/// One app's week: daily energy, how much ran on battery, when it's busiest.
public struct AppDetailView: View {
    let app: DashboardState.AppRow
    let detail: AppDetail?
    let fullWh: Double?
    let close: () -> Void

    public init(app: DashboardState.AppRow, detail: AppDetail?, fullWh: Double?, close: @escaping () -> Void = {}) {
        self.app = app; self.detail = detail; self.fullWh = fullWh; self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AppIcon(path: app.bundlePath).scaleEffect(1.6).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title2.weight(.semibold))
                    Text("Last 7 days").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            if let d = detail, d.totalWh > 0.001 {
                HStack(spacing: 10) {
                    BigTile(title: "Energy", value: wh(d.totalWh), icon: "bolt")
                    BigTile(title: "From battery", value: "\(Int((d.batteryShare * 100).rounded()))%", icon: "battery.50percent")
                    BigTile(title: "Of all apps", value: d.share < 0.01 ? "<1%" : "\(Int((d.share * 100).rounded()))%", icon: "chart.pie")
                }
                Card("Energy per day", caption: "Green is the part used while on battery.") {
                    Chart(d.days) { day in
                        BarMark(x: .value("Day", day.start, unit: .day), y: .value("Wh", day.wh - day.batteryWh))
                            .foregroundStyle(.gray.opacity(0.45))
                        BarMark(x: .value("Day", day.start, unit: .day), y: .value("Wh", day.batteryWh))
                            .foregroundStyle(.green)
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.abbreviated)) } }
                    .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Double.self).map { String(format: "%.1f", $0) } ?? "") Wh") } } }
                    .frame(height: 150)
                }
                Card("When it uses power", caption: busiestCaption(d)) {
                    Chart(Array(d.byHourOfDay.enumerated()), id: \.offset) { h in
                        BarMark(x: .value("Hour", h.offset), y: .value("Wh", h.element), width: .ratio(0.75))
                            .foregroundStyle(.orange.gradient)
                    }
                    .chartXScale(domain: -0.5...23.5)
                    .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { v in AxisValueLabel { Text(hourLabel(v.as(Int.self) ?? 0)) } } }
                    .chartYAxis(.hidden)
                    .frame(height: 90)
                }
                Card("Details") {
                    InfoRow("Busy hours", "\(d.activeHours)")
                    InfoRow("Average while busy", Format.watts(d.activeWatts, digits: 2))
                    InfoRow("Battery per busy hour", perHour(d.activeWatts))
                    InfoRow("Processor time", d.cpuHours < 1 ? "\(Int((d.cpuHours * 60).rounded())) min" : String(format: "%.1f h", d.cpuHours))
                    InfoRow("Wake-ups per hour", d.wakeupsPerHour < 1 ? "<1" : "\(Int(d.wakeupsPerHour.rounded()))")
                }
            } else {
                Text("No energy recorded for \(app.name) this week yet.").foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    func wh(_ v: Double) -> String { v < 10 ? String(format: "%.1f Wh", v) : String(format: "%.0f Wh", v) }
    func hourLabel(_ h: Int) -> String { h == 0 ? "12 AM" : h == 12 ? "Noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM" }
    func perHour(_ w: Double) -> String {
        guard let full = fullWh, full > 1 else { return "—" }
        let p = w / full * 100
        return p < 0.5 ? "<1%" : String(format: "%.0f%%", p)
    }
    func busiestCaption(_ d: AppDetail) -> String {
        guard let h = d.busiestHour else { return "Spread through the day." }
        return "Busiest around \(hourLabel(h).lowercased() == "noon" ? "noon" : hourLabel(h))."
    }
}

// MARK: - Shareable report image

/// A 1200×630 summary of the Battery Report, made to be posted or sent.
public struct ReportShareCard: View {
    let state: DashboardState

    public init(state: DashboardState) { self.state = state }

    public var body: some View {
        let r = state.report
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 14) {
                if Bundle.main.bundlePath.hasSuffix(".app"), let icon = NSApp?.applicationIconImage {
                    Image(nsImage: icon).resizable().frame(width: 60, height: 60)
                } else {
                    Image(systemName: "bolt.fill").font(.system(size: 28, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 56, height: 56)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.green.gradient))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("My Mac's battery").font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Last \(min(14, max(1, Int((r?.days ?? 1).rounded())))) days, measured by Stamina")
                        .font(.system(size: 19)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
            }
            HStack(spacing: 16) {
                stat("Health", Format.percent(state.battery?.health), "of original capacity")
                stat("Cycles", state.battery.map { "\($0.cycleCount)" } ?? "—", "so far")
                stat("A full charge lasts", r?.hoursPerCharge.map { Format.hours(Int(($0 * 60).rounded())) } ?? "—", "at my usual pace")
                stat("On battery", r.map { Format.hours(Int(($0.batteryHoursPerDay * 60).rounded())) } ?? "—", "a day")
            }
            if let r, !r.topApps.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Where the energy goes").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    let top = max(r.topApps.first?.share ?? 1, 0.01)
                    ForEach(Array(r.topApps.prefix(5).enumerated()), id: \.offset) { _, a in
                        HStack(spacing: 12) {
                            Text(a.name).font(.system(size: 20, weight: .medium)).frame(width: 220, alignment: .leading).lineLimit(1)
                            GeometryReader { g in
                                Capsule().fill(LinearGradient(colors: [.green, .mint], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, g.size.width * a.share / top))
                            }
                            .frame(height: 12)
                            Text("\(Int((a.share * 100).rounded()))%").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                                .frame(width: 60, alignment: .trailing)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text(state.effectiveLimit < 100 ? "Charging held at \(state.effectiveLimit)% to keep the battery healthy" : "")
                    .font(.system(size: 17)).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text("stamina-mac.vercel.app").font(.system(size: 17, weight: .medium)).foregroundStyle(.green.opacity(0.9))
            }
        }
        .padding(48)
        .frame(width: 1200, height: 630, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(
            ZStack {
                Color(red: 0.024, green: 0.035, blue: 0.07)
                RadialGradient(colors: [Color(red: 0.12, green: 0.75, blue: 0.42).opacity(0.35), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 700)
                RadialGradient(colors: [Color(red: 0.04, green: 0.56, blue: 0.69).opacity(0.3), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 600)
            }
        )
        .environment(\.colorScheme, .dark)
    }

    func stat(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            Text(value).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.system(size: 15)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

@MainActor
public enum ReportImage {
    public static func png(_ state: DashboardState) -> Data? {
        let r = ImageRenderer(content: ReportShareCard(state: state))
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    public static func save(_ state: DashboardState) {
        guard let data = png(state) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Stamina Battery Report.png"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { try? data.write(to: url) }
    }

    public static func copy(_ state: DashboardState) {
        guard let data = png(state), let img = NSImage(data: data) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
    }
}

@MainActor
public enum CSVSaver {
    public static func save(_ text: String?, kind: CSVKind) {
        guard let text else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = kind.fileName
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
