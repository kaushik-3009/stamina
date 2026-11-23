// Renders UI states to PNG so the UI can be reviewed without Xcode.
//   uipreview [out-dir]         every fixture, light + dark
//   uipreview live [out-dir]    the popover with real data from this Mac

import AppKit
import BatteryCore
import BatteryUI
import SwiftUI

@MainActor
func render<V: View>(_ view: V, dark: Bool, to url: URL) {
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let framed = view
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    let r = ImageRenderer(content: framed)
    r.scale = 2
    guard let cg = r.cgImage else { print("render failed: \(url.lastPathComponent)"); return }
    let rep = NSBitmapImageRep(cgImage: cg)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
    print(url.path)
}

@MainActor
func main() {
    _ = NSApplication.shared   // AppKit colours/icons need an app instance
    var args = Array(CommandLine.arguments.dropFirst())
    let live = args.first == "live"
    if live { args.removeFirst() }
    let out = URL(fileURLWithPath: args.first ?? "previews", isDirectory: true)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    if live {
        // Optional third argument: a copy of a real history database.
        let model = LiveModel(storeURL: args.count > 1 ? URL(fileURLWithPath: args[1]) : nil)
        model.popoverOpen = true
        Thread.sleep(forTimeInterval: 2)
        model.tick()
        render(PopoverView(state: model.state), dark: false, to: out.appendingPathComponent("live.png"))
        render(PopoverView(state: model.state, tab: .apps), dark: false, to: out.appendingPathComponent("live-apps.png"))
        model.windowOpen = true
        Thread.sleep(forTimeInterval: 3)
        model.tick()
        render(DashboardSectionContent(section: .apps, state: model.state).frame(width: 840), dark: false,
               to: out.appendingPathComponent("live-window-apps.png"))
        render(DashboardSectionContent(section: .overview, state: model.state).frame(width: 1000), dark: true,
               to: out.appendingPathComponent("live-window-overview.png"))
        render(DashboardSectionContent(section: .history, state: model.state).frame(width: 1000), dark: true,
               to: out.appendingPathComponent("live-window-history.png"))
        return
    }

    // Onboarding steps (plain SwiftUI, so they render).
    let installer = HelperInstaller()
    let lic = LicenseModel()
    for step in 0..<4 {
        render(OnboardingView(installer: installer, license: lic,
                              conflicts: [ConflictingTool(name: "Battery Toolkit", advice: "Quit Battery Toolkit (by mhaeuser) and remove its helper from Login Items.")],
                              nativeLimit: NativeChargeLimit(limit: 80, reason: "manualChargeLimit"), step: step) {},
               dark: false, to: out.appendingPathComponent("onboarding-\(step).png"))
    }

    render(DashboardSectionContent(section: .battery, state: Fixtures.windowCharging).frame(width: 840), dark: false,
           to: out.appendingPathComponent("window-battery-plugged.png"))
    if let chrome = Fixtures.window.liveApps.first(where: { $0.name == "Google Chrome" }) ?? Fixtures.window.liveApps.first {
        for dark in [false, true] {
            render(AppDetailView(app: chrome, detail: Fixtures.appDetail, fullWh: 52.6), dark: dark,
                   to: out.appendingPathComponent("window-app-detail\(dark ? "-dark" : "").png"))
        }
    }
    let shareState = Fixtures.windowCharging
    if let png = ReportImage.png(shareState) { try? png.write(to: out.appendingPathComponent("report-share.png")) }

    for section in [DashboardSection.overview, .apps, .history, .battery] {
        for dark in [false, true] where !dark || section == .overview {
            render(DashboardSectionContent(section: section, state: Fixtures.window).frame(width: 840), dark: dark,
                   to: out.appendingPathComponent("window-\(section.id.lowercased())\(dark ? "-dark" : "").png"))
        }
    }

    for (name, state) in Fixtures.all {
        for dark in [false, true] {
            render(PopoverView(state: state).tall(), dark: dark,
                   to: out.appendingPathComponent("popover-\(name)\(dark ? "-dark" : "").png"))
            if name == "on-battery" && !dark {
                render(PopoverView(state: state, tab: .apps), dark: false,
                       to: out.appendingPathComponent("popover-\(name)-apps.png"))
                render(PopoverView(state: state, initialAppRange: .day, tab: .apps), dark: false,
                       to: out.appendingPathComponent("popover-\(name)-apps-24h.png"))
                render(PopoverView(state: state, tab: .history).tall(), dark: false,
                       to: out.appendingPathComponent("popover-\(name)-history.png"))
            }
        }
        if name == "on-battery" {
            var st = state
            st.report = Fixtures.report
            var i = InsightInput(); i.report = st.report; i.limit = 100
            i.backgroundApps = [.init(name: "Slack", watts: 0.8)]; i.adapterCutByHelper = true
            st.insights = InsightEngine.insights(i).filter { $0.id.hasPrefix("habit") || $0.id == "background" }
            for dark in [false, true] {
                render(ReportContent(state: st, isPro: true).frame(width: 720), dark: dark,
                       to: out.appendingPathComponent("report\(dark ? "-dark" : "").png"))
            }
            render(ReportContent(state: st, isPro: false).frame(width: 720), dark: false,
                   to: out.appendingPathComponent("report-free.png"))
        }
        if name == "on-battery", let d = state.todayDiff {
            render(TodayDiffCard(diff: d).frame(width: 340).padding(10), dark: false,
                   to: out.appendingPathComponent("today-diff.png"))
        }
        if name == "on-battery" {
            let keys: [(String, MenuBarGlyph.Key)] = [
                ("62% on battery", .init(percent: 62, limit: nil, badge: .none, low: false)),
                ("47% charging to 80", .init(percent: 47, limit: 80, badge: .charging, low: false)),
                ("80% held at limit", .init(percent: 80, limit: 80, badge: .paused, low: false)),
                ("78% resting", .init(percent: 78, limit: 80, badge: .paused, low: false)),
                ("100% full", .init(percent: 100, limit: nil, badge: .paused, low: false)),
                ("8% low", .init(percent: 8, limit: nil, badge: .none, low: true)),
                ("15% charging", .init(percent: 15, limit: nil, badge: .charging, low: false)),
                ("inside 62", .init(percent: 62, limit: nil, badge: .none, low: false, inside: true)),
                ("inside 47 ⚡", .init(percent: 47, limit: 80, badge: .charging, low: false, inside: true)),
                ("inside 80 plug", .init(percent: 80, limit: 80, badge: .paused, low: false, inside: true)),
                ("inside 100", .init(percent: 100, limit: nil, badge: .none, low: false, inside: true)),
                ("inside 8", .init(percent: 8, limit: nil, badge: .none, low: true, inside: true)),
            ]
            for dark in [true, false] {
                let sheet = HStack(spacing: 18) {
                    ForEach(keys, id: \.0) { k in
                        VStack(spacing: 6) {
                            let img = MenuBarGlyph.image(k.1)
                            Image(nsImage: img).resizable().renderingMode(k.1.low ? .original : .template)
                                .frame(width: img.size.width * 3, height: img.size.height * 3)
                            Text(k.0).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                }.padding(12)
                render(sheet, dark: dark, to: out.appendingPathComponent("menubar-glyphs\(dark ? "-dark" : "").png"))
            }
        }
        for style in MenuBarStyle.allCases where name == "on-battery" || name == "charging" {
            render(MenuBarLabel(state: state, style: style).padding(4), dark: true,
                   to: out.appendingPathComponent("menubar-\(name)-\(style.rawValue).png"))
        }
    }
}

MainActor.assumeIsolated { main() }
// SwiftUI tears down AppStorage observers after rendering outside a real app and
// asserts; skip teardown.
fflush(stdout)
exit(0)

extension PopoverView {
    func tall() -> PopoverView { var v = self; v.contentHeight = 520; return v }
}
