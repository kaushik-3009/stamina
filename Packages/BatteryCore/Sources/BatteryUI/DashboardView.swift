import AppKit
import BatteryCore
import Charts
import SwiftUI

/// The full Stamina window: everything, including settings. The popover is the
/// short version and links here.
public enum DashboardSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview", apps = "Apps", history = "History", report = "Battery Report",
         battery = "Battery", charging = "Charging", notifications = "Notifications",
         general = "General", pro = "Pro"
    public var id: String { rawValue }

    static let main: [DashboardSection] = [.overview, .apps, .history, .report, .battery]
    static let settings: [DashboardSection] = [.charging, .notifications, .general, .pro]
    var isSetting: Bool { Self.settings.contains(self) }

    var icon: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .apps: "square.grid.2x2"
        case .history: "chart.xyaxis.line"
        case .report: "chart.bar.doc.horizontal"
        case .battery: "battery.100percent"
        case .charging: "bolt.batteryblock"
        case .notifications: "bell.badge"
        case .general: "gearshape"
        case .pro: "star"
        }
    }
}

/// Which section the main window shows; the popover and menu commands set it.
@MainActor
@Observable
public final class DashboardRouter {
    public static let shared = DashboardRouter()
    public var section: DashboardSection = .overview
    public init() {}
}

public struct DashboardView: View {
    let state: DashboardState
    let actions: PopoverActions
    let helper: HelperModel?
    let license: LicenseModel?
    let updates: UpdateControls?
    @Bindable var router: DashboardRouter

    public init(state: DashboardState, actions: PopoverActions, helper: HelperModel?,
                license: LicenseModel? = nil, updates: UpdateControls? = nil,
                router: DashboardRouter = DashboardRouter(), section: DashboardSection? = nil) {
        self.state = state; self.actions = actions; self.helper = helper
        self.license = license; self.updates = updates; self.router = router
        if let section { router.section = section }
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: Binding<DashboardSection?>(get: { router.section }, set: { if let s = $0 { router.section = s } })) {
                Section {
                    ForEach(DashboardSection.main) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
                Section("Settings") {
                    ForEach(DashboardSection.settings) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarBattery(state: state).padding(12) }
        } detail: {
            let s = router.section
            Group {
                if s.isSetting {
                    settingsPane(s)
                } else {
                    ScrollView {
                        DashboardSectionContent(section: s, state: state, actions: actions)
                            .frame(maxWidth: 1100, alignment: .leading)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(s.rawValue)
            .toolbar {
                ToolbarItem {
                    Menu {
                        Section("History as CSV") {
                            ForEach(CSVKind.allCases) { k in Button(k.title) { actions.exportCSV(k) } }
                        }
                        Section("Battery Report") {
                            Button("Save as Image…") { ReportImage.save(state) }
                            Button("Copy Image") { ReportImage.copy(state) }
                        }
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export history or share your Battery Report")
                }
            }
        }
        .frame(minWidth: 860, minHeight: 580)
    }

    @ViewBuilder
    func settingsPane(_ s: DashboardSection) -> some View {
        switch s {
        case .charging:
            if let helper {
                ChargingSettingsView(helper: helper, nativeLimit: state.chargeLimit, isPro: state.isPro).formStyle(.grouped)
            }
        case .notifications:
            NotificationSettingsView(isPro: state.isPro).formStyle(.grouped)
        case .general:
            if let helper { GeneralSettingsView(helper: helper, updates: updates) }
        case .pro:
            if let license { LicenseSettingsView(license: license).formStyle(.grouped) }
        default:
            EmptyView()
        }
    }
}

/// Small battery summary pinned under the sidebar.
struct SidebarBattery: View {
    let state: DashboardState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.battery.map { "\($0.percent)%" } ?? "—")
                    .font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                Spacer()
                Text(Format.watts(state.systemWatts)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            ChargeBar(percent: state.battery?.percent ?? 0,
                      limit: state.effectiveLimit < 100 ? state.effectiveLimit : nil, color: .green)
            Text(state.statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

/// Your week and what the limit saved, side by side.
struct SavingsDigestRow: View {
    let state: DashboardState
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            WeeklyDigestCard(digest: state.weeklyDigest, historyDays: state.historyDays)
            LimitSavingsCard(savings: state.limitSavings, limit: state.effectiveLimit)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One section's content, without the scroll view (so previews can render it).
public struct DashboardSectionContent: View {
    let section: DashboardSection
    let state: DashboardState
    let actions: PopoverActions

    public init(section: DashboardSection, state: DashboardState, actions: PopoverActions = PopoverActions()) {
        self.section = section; self.state = state; self.actions = actions
    }

    public var body: some View {
        switch section {
        case .overview: OverviewPane(state: state, actions: actions).padding(24)
        case .apps: AppsPane(state: state, actions: actions).padding(24)
        case .history: HistoryPane(state: state).padding(24)
        case .report:
            VStack(alignment: .leading, spacing: 0) {
                SavingsDigestRow(state: state).padding([.horizontal, .top], 24)
                ReportContent(state: state, isPro: state.isPro, openPro: actions.openPro)
            }
        case .battery: BatteryPane(state: state).padding(24)
        default:
            EmptyView()
        }
    }
}

// MARK: - Overview

struct OverviewPane: View {
    let state: DashboardState
    let actions: PopoverActions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Card("Now") {
                    Header(state: state)
                    if let b = state.breakdown { BreakdownBar(breakdown: b).padding(.top, 4) }
                    if !state.devices.isEmpty { Divider(); DeviceStrip(devices: state.devices) }
                }
                .frame(maxWidth: 380, maxHeight: .infinity, alignment: .top)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        BigTile(title: "Mac uses", value: Format.watts(state.systemWatts), icon: "laptopcomputer")
                        BigTile(title: "Battery", value: PowerTiles(state: state).batteryValue, icon: "battery.100percent")
                    }
                    HStack(spacing: 10) {
                        BigTile(title: "Charger", value: state.isPluggedIn ? PowerTiles(state: state).chargerValue : "Unplugged", icon: "powerplug")
                        BigTile(title: timeTitle, value: timeValue, icon: "hourglass")
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                Card("Insights") {
                    if !state.isPro {
                        ProUpsell(count: state.insights.count, openSettings: actions.openPro)
                    } else if state.insights.isEmpty {
                        Label("Nothing is using unusual power.", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green).font(.callout)
                    } else {
                        InsightList(insights: state.insights, perform: actions.perform)
                    }
                    if state.isPro { PredictionList(state: state, boost: actions.boost).padding(.top, 4) }
                }
                VStack(spacing: 16) {
                    Card("Using energy now") {
                        let apps = state.liveApps.isEmpty ? state.dayApps : state.liveApps
                        if apps.isEmpty {
                            Text("Open apps appear here after a moment.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            AppList(apps: Array(apps.prefix(6)), fullWh: state.battery.flatMap(Predictor.fullWh))
                        }
                    }
                    Card("Last 24 hours") {
                        BatteryChart(points: state.history, limit: state.effectiveLimit < 100 ? state.effectiveLimit : nil, height: 150)
                    }
                }
            }
            if state.isPro, let diff = state.todayDiff { TodayDiffCard(diff: diff) }
            SavingsDigestRow(state: state)
        }
    }

    var timeTitle: String { state.mode == .charging ? "To \(state.effectiveLimit)%" : "Time left" }
    var timeValue: String {
        if state.mode == .charging {
            return (state.timeToLimit ?? state.battery?.timeToFull).map(Format.minutes) ?? "—"
        }
        if state.isPluggedIn { return "Plugged in" }
        return (state.timeLeft?.minutes ?? state.battery?.timeToEmpty).map(Format.minutes) ?? "—"
    }
}

struct BigTile: View {
    let title: String
    let value: String
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.35)))
    }
}

// MARK: - Apps

enum WideAppRange: String, CaseIterable { case now = "Now", day = "24 hours", week = "7 days" }

struct AppsPane: View {
    let state: DashboardState
    let actions: PopoverActions
    @State private var range: WideAppRange
    @State private var selected: DashboardState.AppRow?

    init(state: DashboardState, actions: PopoverActions) {
        self.state = state; self.actions = actions
        _range = State(initialValue: state.liveApps.isEmpty ? .day : .now)
    }

    var apps: [DashboardState.AppRow] {
        switch range {
        case .now: state.liveApps
        case .day: state.dayApps
        case .week: state.weekApps
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("", selection: $range) {
                    ForEach(WideAppRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                Spacer()
                Text(caption).font(.callout).foregroundStyle(.secondary)
            }
            Card(range == .now ? "Using energy now" : "Energy by app") {
                if apps.isEmpty {
                    Text(range == .now ? "Open apps appear here after a moment." : "Collecting data. Check back in a few minutes.")
                        .foregroundStyle(.secondary)
                } else {
                    AppTable(apps: apps, range: range, fullWh: state.battery.flatMap(Predictor.fullWh), quit: actions.quitApp,
                             open: { selected = $0 })
                }
            }
            .sheet(item: $selected) { app in
                AppDetailView(app: app, detail: actions.appDetail(app.name), fullWh: state.battery.flatMap(Predictor.fullWh)) {
                    selected = nil
                }
            }
            if !AwakeList.group(state.keepingAwake).isEmpty {
                Card("Keeping your Mac awake") { AwakeList(assertions: state.keepingAwake, showTitle: false) }
            }
            Text("Click an app to see its week. Power is each app's processor energy as measured by macOS, plus its share of the graphics chip's energy by GPU time. The screen, window drawing and radios count under System on the Overview.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    var caption: String {
        let total = apps.reduce(0) { $0 + $1.watts }
        switch range {
        case .now: return "Apps together: \(Format.watts(total, digits: 2))"
        case .day, .week:
            let wh = apps.reduce(0) { $0 + ($1.energyWh ?? 0) }
            return "Apps together: " + String(format: "%.1f Wh", wh) + " · average \(Format.watts(total, digits: 2))"
        }
    }
}

struct AppTable: View {
    let apps: [DashboardState.AppRow]
    let range: WideAppRange
    let fullWh: Double?
    var quit: (String) -> Void = { _ in }
    var open: (DashboardState.AppRow) -> Void = { _ in }

    var body: some View {
        let maxW = max(apps.map(\.watts).max() ?? 0, 0.01)
        let total = max(apps.reduce(0) { $0 + $1.watts }, 0.0001)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("App").frame(maxWidth: .infinity, alignment: .leading)
                Text(range == .now ? "Power" : "Average").frame(width: 80, alignment: .trailing)
                Text("GPU").frame(width: 64, alignment: .trailing)
                if range == .now { Text("CPU").frame(width: 56, alignment: .trailing) }
                else { Text("Energy").frame(width: 72, alignment: .trailing) }
                Text("Share").frame(width: 56, alignment: .trailing)
                Text(range == .now ? "Battery/h" : "Per hour used").frame(width: 92, alignment: .trailing)
                    .help(range == .now ? "Battery per hour at this rate" : "Battery per hour the app is in front, background work included")
                Color.clear.frame(width: 8)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.bottom, 6)
            Divider()
            ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                AppTableRow(app: app, range: range, maxW: maxW, share: app.watts / total, fullWh: fullWh, quit: quit)
                    .onTapGesture { open(app) }
                    .background(i.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03))
            }
        }
    }
}

struct AppTableRow: View {
    let app: DashboardState.AppRow
    let range: WideAppRange
    let maxW: Double
    let share: Double
    let fullWh: Double?
    let quit: (String) -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                AppIcon(path: app.bundlePath)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(app.name).lineLimit(1)
                        if hover && range == .now && app.bundlePath != nil {
                            Button("Quit") { quit(app.name) }.controlSize(.small)
                        }
                    }
                    GeometryReader { g in
                        HStack(spacing: 0) {
                            Capsule().fill(.orange.opacity(0.75))
                                .frame(width: max(3, g.size.width * (app.watts - app.gpuWatts) / maxW))
                            if app.gpuWatts > 0.001 {
                                Capsule().fill(.purple.opacity(0.7))
                                    .frame(width: g.size.width * app.gpuWatts / maxW)
                            }
                        }
                    }
                    .frame(height: 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.watts(app.watts, digits: 2)).frame(width: 80, alignment: .trailing)
            Text(app.gpuWatts >= 0.005 ? Format.watts(app.gpuWatts, digits: 2) : "—")
                .foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
            if range == .now {
                Text(String(format: "%.0f%%", app.cpuPercent)).foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            } else {
                Text(app.energyWh.map { String(format: $0 < 10 ? "%.1f Wh" : "%.0f Wh", $0) } ?? "—")
                    .foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
            }
            Text(share < 0.01 ? "<1%" : String(format: "%.0f%%", share * 100))
                .foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            Text(perHour).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary).opacity(hover ? 1 : 0.35)
        }
        .font(.callout).monospacedDigit()
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.accentColor.opacity(0.08) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help("Show \(app.name)'s week")
    }

    var perHour: String {
        guard let wh = fullWh, wh > 1 else { return "—" }
        if range != .now {
            // Cost per hour of use: energy over the time the app was in front.
            guard let h = app.hoursUsed, h >= 0.25, let e = app.energyWh else { return "—" }
            let p = e / h / wh * 100
            return p < 0.5 ? "<1%" : String(format: "%.0f%%", p)
        }
        let p = app.watts / wh * 100
        return p < 0.5 ? "<1%" : String(format: "%.0f%%", p)
    }
}

// MARK: - History

struct HistoryPane: View {
    let state: DashboardState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card("Battery level, last 24 hours") {
                BatteryChart(points: state.history, limit: state.effectiveLimit < 100 ? state.effectiveLimit : nil, height: 220)
            }
            Card("Power draw, last 24 hours", caption: powerCaption) { PowerChart(points: state.history) }
            if state.isPro, let diff = state.todayDiff { TodayDiffCard(diff: diff) }
            SavingsDigestRow(state: state)
            if let r = state.report, !r.chargeSessions.isEmpty, state.isPro {
                Card("Recent charges") { ChargeSessionList(sessions: r.chargeSessions) }
            }
        }
    }

    var powerCaption: String {
        let w = state.history.compactMap(\.systemWatts)
        guard !w.isEmpty else { return "Total power the Mac used, minute by minute." }
        let avg = w.reduce(0, +) / Double(w.count)
        return "Average \(Format.watts(avg)), peak \(Format.watts(w.max())). Total power the Mac used, minute by minute."
    }
}

struct BatteryChart: View {
    let points: [DashboardState.HistoryPoint]
    let limit: Int?
    var height: CGFloat = 160

    var body: some View {
        if points.count < 2 {
            Text("History fills in as the app runs.").font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height)
        } else {
            Chart {
                ForEach(points, id: \.time) { p in
                    AreaMark(x: .value("Time", p.time), y: .value("%", p.percent))
                        .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .green.opacity(0.03)],
                                                         startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", p.time), y: .value("%", p.percent))
                        .foregroundStyle(.green)
                        .interpolationMethod(.monotone)
                }
                if let limit {
                    RuleMark(y: .value("Limit", limit))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Limit \(limit)%").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { AxisGridLine(); AxisValueLabel() } }
            .chartXScale(domain: Format.dayDomain(points.map(\.time)))
            .chartXAxis { AxisMarks(values: Format.hourTicks(Format.dayDomain(points.map(\.time)), every: 3)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
            .frame(height: height)
        }
    }
}

struct PowerChart: View {
    let points: [DashboardState.HistoryPoint]

    var body: some View {
        let pts = points.filter { $0.systemWatts != nil }
        if pts.count < 2 {
            Text("Power history fills in as the app runs.").font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 140)
        } else {
            Chart(pts, id: \.time) { p in
                AreaMark(x: .value("Time", p.time), y: .value("W", p.systemWatts ?? 0))
                    .foregroundStyle(.linearGradient(colors: [.orange.opacity(0.35), .orange.opacity(0.03)],
                                                     startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", p.time), y: .value("W", p.systemWatts ?? 0))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Double.self).map { Int($0) } ?? 0) W") } } }
            .chartXScale(domain: Format.dayDomain(points.map(\.time)))
            .chartXAxis { AxisMarks(values: Format.hourTicks(Format.dayDomain(points.map(\.time)), every: 3)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
            .frame(height: 140)
        }
    }
}

// MARK: - Battery

struct BatteryPane: View {
    let state: DashboardState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let b = state.battery {
                HStack(spacing: 10) {
                    BigTile(title: "Health", value: Format.percent(b.health), icon: "heart")
                    BigTile(title: "Cycles", value: "\(b.cycleCount)" + (b.designCycleCount.map { " / \($0)" } ?? ""),
                            icon: "arrow.triangle.2.circlepath")
                    BigTile(title: "Temperature", value: Format.celsius(b.temperature), icon: "thermometer.medium")
                }
                if let h = state.healthForecast {
                    Card("Health outlook") {
                        Text(outlook(h)).font(.callout)
                        Text(h.basis).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if state.healthHistory.count >= 3 {
                    HealthTimelineCard(points: state.healthHistory, limitSince: state.limitSince)
                }
                HStack(alignment: .top, spacing: 16) {
                    Card("Capacity") {
                        InfoRow("Full charge", b.fullChargeCapacity.map { "\($0) mAh" })
                        InfoRow("Design", b.designCapacity.map { "\($0) mAh" })
                        InfoRow("Remaining now", b.remainingCapacity.map { "\($0) mAh" })
                        InfoRow("Energy when full", Predictor.fullWh(b).map { String(format: "%.0f Wh", $0) })
                    }
                    Card("Right now") {
                        InfoRow("Voltage", String(format: "%.2f V", Double(b.voltage) / 1000))
                        InfoRow("Current", "\(b.amperage) mA")
                        InfoRow("Battery power", PowerTiles(state: state).batteryValue)
                        InfoRow("Mac uses", Format.watts(state.systemWatts))
                    }
                }
                if !state.devices.isEmpty { DevicesCard(devices: state.devices) }
                ScreenCalibrationCard()
                Card("Charger") {
                    if let check = state.chargerCheck { ChargerCheckView(check: check) }
                    if let a = b.adapter, state.isPluggedIn {
                        InfoRow("Adapter", a.isWireless ? "Wireless" : a.profiles.isEmpty ? "USB" : "USB-C Power Delivery")
                        InfoRow("Rated", a.watts.map { "\($0) W" })
                        InfoRow("Negotiated", a.voltage.flatMap { v in a.current.map { String(format: "%.0f V · %.2f A", Double(v) / 1000, Double($0) / 1000) } })
                        InfoRow("Drawing now", Format.watts(state.adapterWatts))
                        InfoRow("Charge limit", state.effectiveLimit < 100 ? "\(state.effectiveLimit)%" : "Off")
                    } else {
                        Text("Not plugged in.").foregroundStyle(.secondary)
                    }
                }
                if !state.chargers.isEmpty {
                    ChargersCard(chargers: state.chargers,
                                 current: state.isPluggedIn ? b.adapter.flatMap { ChargerRecord.from($0, peak: nil)?.key } : nil)
                }
            } else {
                Text(state.error ?? "Reading battery…").foregroundStyle(.secondary)
            }
        }
    }

    func outlook(_ h: HealthForecast) -> String {
        if let d = h.date80 { return "At this rate it reaches 80% around \(d.formatted(.dateTime.month(.wide).year()))." }
        if let c = h.cyclesTo80, c > 0 { return "About \(c) more cycles until 80%." }
        return "Health \(Int((h.health * 100).rounded()))%."
    }
}

struct InfoRow: View {
    let label: String
    let value: String?
    init(_ label: String, _ value: String?) { self.label = label; self.value = value }
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value ?? "—").monospacedDigit()
        }
        .font(.callout)
    }
}
