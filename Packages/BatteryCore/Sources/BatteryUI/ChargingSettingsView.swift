import BatteryCore
import ChargeControl
import SwiftUI

struct ChargingSettingsView: View {
    let helper: HelperModel
    let nativeLimit: NativeChargeLimit?

    @State private var draftLimit: Double = 80
    @State private var editing = false

    var body: some View {
        Form {
            if let s = helper.status {
                controls(s)
            } else {
                Section {
                    Label("Charge control helper isn't running.", systemImage: "exclamationmark.triangle")
                    Text("It needs admin rights once to install. For now (dev build) run `make helper` in the project folder.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let e = helper.error {
                        Text(e).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Button("Check again") { Task { await helper.refresh() } }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            // Poll while the tab is visible.
            while !Task.isCancelled {
                await helper.refresh()
                if !editing, let l = helper.status?.config.limit { draftLimit = Double(l) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    @ViewBuilder
    private func controls(_ s: HelperStatus) -> some View {
        let c = s.config
        Section {
            Toggle("Limit charging", isOn: Binding(
                get: { c.limit < 100 },
                set: { on in Task { await helper.update { $0.limit = on ? 80 : 100 } } }))
            if c.limit < 100 {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Stop charging at")
                        Spacer()
                        Text("\(Int(draftLimit))%").monospacedDigit().fontWeight(.semibold)
                    }
                    Slider(value: $draftLimit, in: 20...95, step: 5) { e in
                        editing = e
                        if !e { Task { await helper.update { $0.limit = Int(draftLimit) } } }
                    }
                }
                Stepper("Resume charging at \(c.resumeAt)%", value: Binding(
                    get: { c.sailRange },
                    set: { v in Task { await helper.update { $0.sailRange = v } } }),
                    in: ChargeConfig.sailRangeRange)
            }
        } footer: {
            Text(s.reason).foregroundStyle(s.adapterCut ? .blue : .secondary)
        }

        Section {
            if let d = c.dischargeTo {
                LabeledContent("Discharging to \(d)%") {
                    Button("Stop") { Task { await helper.update { $0.dischargeTo = nil } } }
                }
            } else {
                LabeledContent("Run on battery while plugged in") {
                    Button("Discharge to \(c.limit < 100 ? c.limit : 80)%") {
                        Task { await helper.update { $0.dischargeTo = c.limit < 100 ? c.limit : 80 } }
                    }
                    .disabled(!s.pluggedIn)
                }
            }
            Picker("MagSafe light", selection: Binding(
                get: { c.led },
                set: { v in Task { await helper.update { $0.led = v } } })) {
                Text("Automatic").tag(ChargeConfig.LEDMode.system)
                Text("Off").tag(ChargeConfig.LEDMode.off)
            }
        }

        if let n = nativeLimit {
            Section {
                Text("macOS Charge Limit is set to \(n.limit)% (System Settings → Battery). macOS holds the battery there itself; this app only acts when your limit is lower.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        if let e = s.lastError {
            Text(e).font(.caption).foregroundStyle(.red)
        }
    }
}
