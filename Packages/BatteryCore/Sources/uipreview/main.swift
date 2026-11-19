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
        let model = LiveModel(storeURL: nil)
        model.popoverOpen = true
        Thread.sleep(forTimeInterval: 2)
        model.tick()
        render(PopoverView(state: model.state), dark: false, to: out.appendingPathComponent("live.png"))
        render(PopoverView(state: model.state, tab: .apps), dark: false, to: out.appendingPathComponent("live-apps.png"))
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

    for (name, state) in Fixtures.all {
        for dark in [false, true] {
            render(PopoverView(state: state).tall(), dark: dark,
                   to: out.appendingPathComponent("popover-\(name)\(dark ? "-dark" : "").png"))
            if name == "on-battery" && !dark {
                render(PopoverView(state: state, tab: .apps), dark: false,
                       to: out.appendingPathComponent("popover-\(name)-apps.png"))
                render(PopoverView(state: state, initialAppRange: .day, tab: .apps), dark: false,
                       to: out.appendingPathComponent("popover-\(name)-apps-24h.png"))
                render(PopoverView(state: state, tab: .history), dark: false,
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
