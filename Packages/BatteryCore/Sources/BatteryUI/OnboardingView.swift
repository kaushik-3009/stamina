import AppKit
import BatteryCore
import ServiceManagement
import SwiftUI

/// First-run assistant: what the app does, helper approval, things to know.
public struct OnboardingView: View {
    let installer: HelperInstaller
    let license: LicenseModel
    let conflicts: [ConflictingTool]
    let nativeLimit: NativeChargeLimit?
    let onFinish: () -> Void

    @State private var step: Int
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    public init(installer: HelperInstaller, license: LicenseModel, conflicts: [ConflictingTool] = ConflictDetector.detect(),
                nativeLimit: NativeChargeLimit? = NativeChargeLimit.current(), step: Int = 0, onFinish: @escaping () -> Void) {
        self.installer = installer; self.license = license; self.conflicts = conflicts
        self.nativeLimit = nativeLimit; self.onFinish = onFinish
        _step = State(initialValue: step)
    }

    static let steps = 4

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: helper
                case 2: goodToKnow
                default: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(28)

            Divider()
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<Self.steps, id: \.self) { i in
                        Circle().fill(i == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == Self.steps - 1 ? "Start using Stamina" : "Continue") {
                    if step == Self.steps - 1 { onFinish() } else { step += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 440)
        .bringsWindowForward()
        .onAppear { installer.refresh() }
    }

    // MARK: Steps

    var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text("Welcome to Stamina").font(.title.weight(.semibold))
            Text("A tiny menu bar app that shows what's draining your battery, predicts how long it will last, and keeps it healthy with a charge limit.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                bullet("chart.bar.xaxis", "Live power use, per app, with plain-English insights")
                bullet("bolt.batteryblock", "Charge limits, sailing, heat protection, schedules")
                bullet("lock.shield", "Everything stays on this Mac — no accounts, no tracking")
                bullet("leaf", "Uses about 20 MB of memory and almost no CPU")
            }
            .padding(.top, 4)
        }
    }

    var helper: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Charge control").font(.title2.weight(.semibold))
            Text("Limiting charging needs a small helper that runs with admin rights. It only accepts commands from this app, never touches anything but charging and the MagSafe light, and returns your Mac to normal charging if it's removed.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GroupBox {
                HStack {
                    switch installer.state {
                    case .installed(let dev):
                        Label(dev ? "Helper installed (developer install)" : "Helper installed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .needsApproval:
                        Label("Waiting for your approval in System Settings → Login Items", systemImage: "hand.raised")
                        Spacer()
                        Button("Open Settings") { installer.openApproval() }
                    case .notInstalled:
                        Label("Not installed", systemImage: "circle.dashed")
                        Spacer()
                        Button("Install helper…") { installer.install() }
                    case .unavailable(let why):
                        Label(why, systemImage: "wrench.and.screwdriver").font(.callout)
                    }
                }
                .padding(6)
            }
            if let e = installer.error { Text(e).font(.caption).foregroundStyle(.red) }
            Text("You can skip this — monitoring and insights work without it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task {
            while !Task.isCancelled {
                installer.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    var goodToKnow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Good to know").font(.title2.weight(.semibold))
            if !conflicts.isEmpty {
                ForEach(conflicts) { c in
                    note("exclamationmark.triangle.fill", .orange, "\(c.name) is installed", c.advice)
                }
            }
            if let n = nativeLimit {
                note("info.circle.fill", .blue, "macOS Charge Limit is on (\(n.limit)%)",
                     "macOS already holds your battery at \(n.limit)%. This app adds lower limits, sailing and schedules on top.")
            }
            note("sun.min.fill", .yellow, "The screen may dim slightly when a limit is reached",
                 "To hold a limit your Mac runs from its battery while plugged in, so macOS applies its on-battery display setting. Turn off \"Slightly dim the display on battery\" in System Settings → Battery → Options to avoid it.")
            note("moon.fill", .indigo, "While asleep", "Limits can't act while your Mac sleeps; it charges normally if the battery is low at bedtime.")
        }
    }

    var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(.green)
            Text("You're all set").font(.title.weight(.semibold))
            Text("Stamina lives in your menu bar. Insights get smarter after a few days as it learns your routine.")
                .foregroundStyle(.secondary)
            Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: { on in
                openAtLogin = on
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }))
            Text(license.plan.label == "Free" ? "You're on the free plan." : "\(license.plan.label) — all Pro features are unlocked.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    func bullet(_ icon: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(.tint).frame(width: 20) }
    }

    func note(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
