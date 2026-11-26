import AppKit
import BatteryCore
import Charts
import SwiftUI

public struct PopoverActions {
    public var openSettings: () -> Void = {}
    public var quit: () -> Void = {}
    public var quitApp: (String) -> Void = { _ in }
    /// Raise the limit to this percent for the next 24 h (nil cancels).
    public var boost: (Int?) -> Void = { _ in }
    public var openReport: () -> Void = {}
    public var keyboardLightOff: () -> Void = {}
    /// Charge to a target until a time (calendar advice).
    public var topUp: (Int, Date) -> Void = { _, _ in }
    /// Sets a weekly top-up schedule (weekdays, ready-by hour and minute).
    public var scheduleTopUp: (Set<Int>, Int, Int) -> Void = { _, _, _ in }
    /// Opens the full Stamina window.
    public var openDashboard: () -> Void = {}
    /// One app's last week (nil when there's no history).
    public var appDetail: (String) -> AppDetail? = { _ in nil }
    /// Saves history as CSV (asks where).
    public var exportCSV: (CSVKind) -> Void = { _ in }
    /// Opens the Pro page (unlock or manage the license).
    public var openPro: () -> Void = {}
    public init(openSettings: @escaping () -> Void = {}, quit: @escaping () -> Void = {},
                quitApp: @escaping (String) -> Void = { _ in }, boost: @escaping (Int?) -> Void = { _ in },
                openReport: @escaping () -> Void = {}, keyboardLightOff: @escaping () -> Void = {},
                topUp: @escaping (Int, Date) -> Void = { _, _ in }, openDashboard: @escaping () -> Void = {}) {
        self.openSettings = openSettings; self.quit = quit; self.quitApp = quitApp; self.boost = boost
        self.openReport = openReport; self.keyboardLightOff = keyboardLightOff; self.topUp = topUp
        self.openDashboard = openDashboard
    }

    func perform(_ a: Insight.Action) {
        switch a {
        case .quitApp(let name): quitApp(name)
        case .keyboardLightOff: keyboardLightOff()
        case .topUp(let target, let until): topUp(target, until)
        case .scheduleTopUp(let days, let h, let m): scheduleTopUp(days, h, m)
        }
    }
}

public enum PopoverTab: String, CaseIterable, Sendable {
    case insights = "Insights", apps = "Apps", history = "History"
}

/// The menu bar window: the full picture at a glance, with the Stamina window
/// one click away for more.
public struct PopoverView: View {
    let state: DashboardState
    let actions: PopoverActions
    let initialAppRange: AppRange
    @State private var tab: PopoverTab

    public init(state: DashboardState, actions: PopoverActions = PopoverActions(),
                initialAppRange: AppRange = .now, tab: PopoverTab = .insights) {
        self.state = state; self.actions = actions; self.initialAppRange = initialAppRange
        _tab = State(initialValue: tab)
    }

    static let contentHeight: CGFloat = 300
    /// Previews pass a larger value (ImageRenderer can't draw the ScrollView).
    public var contentHeight: CGFloat = PopoverView.contentHeight

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Header(state: state, expand: actions.openDashboard)
            PowerTiles(state: state)
            if let b = state.breakdown { BreakdownBar(breakdown: b) }
            if !state.devices.isEmpty { DeviceStrip(devices: state.devices) }
            TabBar(tab: $tab)
            // Fixed height so switching tabs doesn't resize the menu bar window.
            ViewThatFits(in: .vertical) {
                tabContent
                ScrollView { tabContent }.scrollIndicators(.never)
            }
            .frame(height: contentHeight, alignment: .top)
            Divider()
            Footer(state: state, actions: actions)
        }
        .padding(16)
        .frame(width: 340)
    }

    var tabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch tab {
            case .insights:
                if state.isPro {
                    if !state.insights.isEmpty { InsightList(insights: Array(state.insights.prefix(3)), perform: actions.perform) }
                    if let s = state.limitSavings, s.heldHours >= 1 { SavingsLine(savings: s) }
                    PredictionList(state: state, boost: actions.boost)
                    if state.insights.isEmpty && state.timeLeft == nil && state.healthForecast == nil {
                        AllGood()
                    }
                } else {
                    if let s = state.limitSavings, s.heldHours >= 1 { SavingsLine(savings: s) }
                    ProUpsell(count: state.insights.count, openSettings: actions.openPro)
                }
            case .apps:
                AppSection(live: state.liveApps, day: state.dayApps, initial: initialAppRange,
                           fullWh: state.battery.flatMap(Predictor.fullWh))
                if !AwakeList.group(state.keepingAwake).isEmpty {
                    AwakeList(assertions: state.keepingAwake)
                }
            case .history:
                HistoryChart(points: state.history, limit: state.effectiveLimit < 100 ? state.effectiveLimit : nil)
                if let d = state.weeklyDigest {
                    DigestSummary(digest: d)
                } else if state.historyDays < 7 {
                    let left = max(1, Int((7 - state.historyDays).rounded(.up)))
                    Text("Weekly summary starts in \(left) day\(left == 1 ? "" : "s").")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if state.isPro, let diff = state.todayDiff {
                    TodayDiffCard(diff: diff)
                }
                Button(action: actions.openReport) {
                    Label("Open the Battery Report: weekly patterns and charging habits", systemImage: "chart.bar.doc.horizontal")
                        .font(.callout)
                }
                .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AllGood: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").font(.title2).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("All good").font(.callout.weight(.medium))
                Text("Nothing is using unusual power. Predictions appear after a few hours of use.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.green.opacity(0.08)))
    }
}

struct TabBar: View {
    @Binding var tab: PopoverTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PopoverTab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    Text(t.rawValue)
                        .font(.callout.weight(tab == t ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(tab == t ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
    }
}

// MARK: - Header

struct Header: View {
    let state: DashboardState
    var expand: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.battery.map { "\($0.percent)%" } ?? "—")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Label(modeLabel, systemImage: modeIcon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(modeColor)
                if let expand {
                    FooterButton(icon: "arrow.up.left.and.arrow.down.right", help: "Open the full Stamina window", action: expand)
                        .padding(.leading, 2)
                }
            }
            ChargeBar(percent: state.battery?.percent ?? 0, limit: effectiveLimit, color: modeColor)
            Text(state.statusLine)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let limit = state.heldOnCharger {
                HoldNote(limit: limit)
            }
        }
    }

    var effectiveLimit: Int? {
        if let l = state.helper?.config.limit, l < 100 { return l }
        return state.chargeLimit?.limit
    }

    var modeLabel: String {
        switch state.mode {
        case .charging: "Charging"
        case .onBattery: "Battery"
        case .holding: state.heldOnCharger != nil ? "On charger" : "Not charging"
        case .full: "Full"
        case .sailing: "Using battery"
        }
    }
    var modeIcon: String {
        switch state.mode {
        case .charging: "bolt.fill"
        case .onBattery: "battery.75percent"
        case .holding: "powerplug.fill"
        case .full: "checkmark.circle.fill"
        case .sailing: "arrow.down.circle.fill"
        }
    }
    var modeColor: Color {
        switch state.mode {
        case .charging: .green
        case .onBattery: (state.battery?.percent ?? 100) <= 10 ? .red : (state.battery?.percent ?? 100) <= 20 ? .orange : .primary
        case .holding: .teal
        case .full: .green
        case .sailing: .blue
        }
    }
}

/// Says plainly what holding at the limit means, since "not charging" alone
/// reads like something is wrong.
struct HoldNote: View {
    let limit: Int

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "powerplug.fill")
                .font(.callout)
                .foregroundStyle(.teal)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Mac is running on the charger")
                    .font(.callout.weight(.medium))
                Text("The battery rests at \(limit)%, not charging or draining, so it wears slower.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.teal.opacity(0.12)))
    }
}

struct ChargeBar: View {
    let percent: Int
    let limit: Int?
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(LinearGradient(colors: [fill.opacity(0.75), fill], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, g.size.width * CGFloat(percent) / 100))
                if let limit, limit < 100 {
                    Rectangle().fill(.secondary)
                        .frame(width: 2, height: g.size.height + 6)
                        .offset(x: g.size.width * CGFloat(limit) / 100 - 1)
                }
            }
        }
        .frame(height: 8)
    }

    /// The text keeps the mode colour; the bar always has a colour of its own.
    var fill: Color { color == .primary ? .orange : color }
}

// MARK: - Power tiles

struct PowerTiles: View {
    let state: DashboardState

    var body: some View {
        HStack(spacing: 8) {
            Tile(title: "Mac uses", value: Format.watts(state.systemWatts), icon: "laptopcomputer")
            Tile(title: "Battery", value: batteryValue, icon: "battery.100percent")
            Tile(title: "Charger", value: chargerValue, icon: "powerplug")
        }
    }

    var batteryValue: String {
        guard let w = state.battery?.batteryWatts else { return "—" }
        if abs(w) < 0.05 { return state.isPluggedIn ? "Resting" : "Idle" }
        return (w > 0 ? "+" : "−") + Format.watts(w)
    }

    var chargerValue: String {
        guard state.isPluggedIn else { return "—" }
        if state.helper?.adapterCut == true { return "Off for now" }
        let now = Format.watts(state.adapterWatts)
        if let rated = state.battery?.adapter?.watts, let w = state.adapterWatts {
            return String(format: "%.1f / %d W", w, rated)
        }
        return now
    }
}

struct Tile: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.6)))
    }
}

// MARK: - Breakdown

struct BreakdownBar: View {
    let breakdown: PowerBreakdown

    var parts: [(String, Double, Color)] {
        [("Display", breakdown.display, .yellow), ("Apps", breakdown.apps, .orange), ("System", breakdown.system, .gray)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { p in
                        if p.1 > 0 {
                            Rectangle().fill(p.2.opacity(0.8))
                                .frame(width: max(2, (g.size.width - 4) * p.1 / max(breakdown.total, 0.01)))
                        }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 6)
            HStack(spacing: 12) {
                ForEach(parts, id: \.0) { p in
                    HStack(spacing: 4) {
                        Circle().fill(p.2.opacity(0.8)).frame(width: 6, height: 6)
                        Text("\(p.0) \(Format.watts(p.1))").monospacedDigit()
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .help("Display is estimated from brightness; Apps is measured per-process energy; System is everything else (memory, storage, radios, idle chip).")
    }
}

// MARK: - Pro upsell

struct ProUpsell: View {
    let count: Int
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.orange)
                Text(count > 0 ? "\(count) insight\(count == 1 ? "" : "s") about your battery" : "Insights & predictions")
                    .font(.callout.weight(.semibold))
                Spacer()
                ProBadge()
            }
            Text("See what's draining your battery, how long it will last, when to charge, and how your battery's health is trending.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Unlock Pro…", action: openSettings)
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.orange.opacity(0.08)))
    }
}

// MARK: - Predictions

struct PredictionList: View {
    let state: DashboardState
    var boost: (Int?) -> Void = { _ in }

    var body: some View {
        let rows = self.rows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Predictions")
                ForEach(rows, id: \.title) { r in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: r.icon).foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.title).font(.callout)
                            if !r.detail.isEmpty {
                                Text(r.detail).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let a = r.action {
                                ActionButton(title: a.title, color: .blue, action: a.run).padding(.top, 3)
                            }
                        }
                    }
                }
            }
        }
    }

    struct RowAction { let title: String; let run: () -> Void }
    struct Row {
        let icon: String; let title: String; let detail: String
        var action: RowAction? = nil
    }

    /// One-tap follow-up for the charging advice (needs the helper).
    var adviceAction: RowAction? {
        guard let helper = state.helper else { return nil }
        if let b = helper.config.boost, b.until > Date() {
            return RowAction(title: "Cancel boost to \(b.target)%") { boost(nil) }
        }
        guard let target = state.advice?.suggestedLimit, target > state.effectiveLimit else { return nil }
        return RowAction(title: "Charge to \(target)% for the next day") { boost(target) }
    }

    var rows: [Row] {
        var out: [Row] = []
        if let t = state.timeLeft {
            let plugged = state.isPluggedIn
            let range = "\(Format.hours(t.low))–\(Format.hours(t.high))"
            out.append(Row(icon: "hourglass",
                           title: plugged ? "Unplugged now: about \(Format.minutes(t.minutes))"
                                          : "\(Format.minutes(t.minutes)) left",
                           detail: "Likely \(range) · based on \(t.basis)"))
        }
        if let a = state.advice {
            out.append(Row(icon: "calendar.badge.clock", title: a.title, detail: a.detail, action: adviceAction))
        }
        if let h = state.healthForecast {
            var detail = "\(h.basis)"
            if let d = h.date80 {
                detail = "Reaches 80% around \(d.formatted(.dateTime.month(.abbreviated).year())) · \(h.basis)"
            } else if let c = h.cyclesTo80, c > 0 {
                detail = "About \(c) more cycles to 80% · \(h.basis)"
            }
            out.append(Row(icon: "heart.text.square", title: "Health \(Int((h.health * 100).rounded()))%", detail: detail))
        }
        return out
    }
}

// MARK: - Insights

struct InsightList: View {
    let insights: [Insight]
    var perform: (Insight.Action) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(insights) { i in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: i.icon)
                        .foregroundStyle(color(i.severity))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title).font(.callout.weight(.medium))
                        Text(i.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let a = i.action {
                            ActionButton(title: title(a), color: color(i.severity)) { perform(a) }
                                .padding(.top, 3)
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(color(i.severity).opacity(0.08)))
            }
        }
    }

    func title(_ a: Insight.Action) -> String {
        switch a {
        case .quitApp(let name): "Quit \(name)"
        case .keyboardLightOff: "Turn off keyboard light"
        case .topUp(let t, _): "Charge to \(t)%"
        case .scheduleTopUp: "Schedule top-up"
        }
    }

    func color(_ s: Insight.Severity) -> Color {
        switch s {
        case .warning: .orange
        case .tip: .blue
        case .info: .green
        }
    }
}

// MARK: - History chart

struct HistoryChart: View {
    let points: [DashboardState.HistoryPoint]
    let limit: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Last 24 hours")
            if points.count < 2 {
                Text("History fills in as the app runs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.4)))
            } else {
                Chart {
                    ForEach(points, id: \.time) { p in
                        AreaMark(x: .value("Time", p.time), y: .value("%", p.percent))
                            .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .green.opacity(0.05)],
                                                             startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", p.time), y: .value("%", p.percent))
                            .foregroundStyle(.green)
                            .interpolationMethod(.monotone)
                    }
                    if let limit, limit < 100 {
                        RuleMark(y: .value("Limit", limit))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine(); AxisValueLabel() } }
                .chartXScale(domain: Format.dayDomain(points.map(\.time)))
            .chartXAxis { AxisMarks(values: Format.hourTicks(Format.dayDomain(points.map(\.time)), every: 6)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
                .frame(height: 90)
            }
        }
    }
}

// MARK: - App lists

public enum AppRange: String, CaseIterable, Sendable { case now = "Now", day = "24 h" }

struct AppSection: View {
    let live: [DashboardState.AppRow]
    let day: [DashboardState.AppRow]
    let fullWh: Double?
    @State private var range: AppRange

    init(live: [DashboardState.AppRow], day: [DashboardState.AppRow], initial: AppRange, fullWh: Double? = nil) {
        self.live = live; self.day = day; self.fullWh = fullWh
        _range = State(initialValue: initial == .now && live.isEmpty ? .day : initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(range == .now ? "Using energy now" : "Average over 24 hours")
                Spacer()
                HStack(spacing: 2) {
                    ForEach(AppRange.allCases, id: \.self) { r in
                        Button { range = r } label: {
                            Text(r.rawValue)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(range == r ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            let apps = range == .now ? live : day
            if apps.isEmpty {
                Text(range == .now ? "Open apps appear here after a moment." : "Collecting data. Check back in a few minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                AppList(apps: apps, fullWh: fullWh)
            }
        }
    }
}

struct AppList: View {
    let apps: [DashboardState.AppRow]
    var fullWh: Double?

    /// Watts as share of a full battery per hour — easier to feel than watts.
    func perHour(_ w: Double) -> String? {
        guard let wh = fullWh, wh > 1 else { return nil }
        let p = w / wh * 100
        return p < 0.5 ? "<1%/h" : String(format: "%.0f%%/h", p)
    }

    var body: some View {
        let top = Array(apps.prefix(5))
        let maxW = max(top.map(\.watts).max() ?? 0, 0.01)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(top) { app in
                HStack(spacing: 8) {
                    AppIcon(path: app.bundlePath)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(app.name).lineLimit(1)
                            Spacer()
                            if let ph = perHour(app.watts) {
                                Text(ph).monospacedDigit().foregroundStyle(.primary.opacity(0.8))
                            }
                            Text(Format.watts(app.watts, digits: 2))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 56, alignment: .trailing)
                        }
                        .font(.callout)
                        GeometryReader { g in
                            Capsule().fill(.orange.opacity(0.7))
                                .frame(width: max(3, g.size.width * app.watts / maxW))
                        }
                        .frame(height: 3)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: top.map(\.id))
    }
}

struct AppIcon: View {
    let path: String?

    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View {
        if let icon {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 20, height: 20)
        } else {
            Image(systemName: "gearshape.fill").font(.system(size: 13)).foregroundStyle(.tertiary)
                .frame(width: 20, height: 20)
        }
    }

    /// The app's icon rasterised once at 40 px (a plain bitmap is cheaper to keep
    /// and draws correctly everywhere, including offscreen renders).
    @MainActor var icon: NSImage? {
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        if let i = Self.cache[path] { return i }
        let src = NSWorkspace.shared.icon(forFile: path)
        let px = 40
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        src.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let i = NSImage(size: NSSize(width: 20, height: 20))
        i.addRepresentation(rep)
        Self.cache[path] = i
        return i
    }
}

struct AwakeList: View {
    let assertions: [PowerAssertion]
    var showTitle = true

    struct Group { let name: String; let display: Bool; let reasons: String }

    /// One row per app; drops powerd's own short-lived bookkeeping assertions.
    static func group(_ list: [PowerAssertion]) -> [Group] {
        let visible = list.filter { $0.processName != "powerd" }
        var order: [String] = []
        var byName: [String: [PowerAssertion]] = [:]
        for a in visible {
            if byName[a.processName] == nil { order.append(a.processName) }
            byName[a.processName, default: []].append(a)
        }
        return order.prefix(4).map { name in
            let items = byName[name] ?? []
            var seen = Set<String>()
            let reasons = items.map(\.name).filter { seen.insert($0).inserted }.joined(separator: ", ")
            return Group(name: name, display: items.contains(where: \.keepsDisplayOn), reasons: reasons)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showTitle { SectionTitle("Keeping your Mac awake") }
            ForEach(Self.group(assertions), id: \.name) { g in
                HStack(spacing: 6) {
                    Image(systemName: g.display ? "display" : "moon.zzz")
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(g.name).font(.callout)
                    Text(g.reasons).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Footer

struct Footer: View {
    let state: DashboardState
    let actions: PopoverActions

    var body: some View {
        HStack(spacing: 10) {
            if let b = state.battery {
                Stat(icon: "heart.fill", text: Format.percent(b.health), tint: .pink, help: "Battery health")
                Stat(icon: "arrow.triangle.2.circlepath", text: "\(b.cycleCount)", tint: .blue, help: "Charge cycles")
                if let t = b.temperature {
                    Stat(icon: "thermometer.medium", text: "\(Int(t.rounded()))°", tint: t >= 40 ? .red : .orange,
                         help: "Battery temperature")
                }
            }
            Spacer(minLength: 4)
            if let p = state.planLabel {
                Button(action: actions.openPro) {
                    Text(p).font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Your plan")
            }
            HStack(spacing: 2) {
                FooterButton(icon: "chart.bar.doc.horizontal", help: "Battery Report", action: actions.openReport)
                FooterButton(icon: "gearshape", help: "Settings", action: actions.openSettings)
                FooterButton(icon: "power", help: "Quit", action: actions.quit)
            }
        }
    }
}

struct FooterButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct Stat: View {
    let icon: String
    let text: String
    var tint: Color = .secondary
    var help: String = ""
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.primary.opacity(0.85))
        }
        .lineLimit(1)
        .fixedSize()
        .help(help)
    }
}

struct ActionButton: View {
    let title: String
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.15)))
                .foregroundStyle(color)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }
}
