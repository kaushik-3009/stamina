import BatteryCore
import ChargeControl
import SwiftUI

struct ChargingSettingsView: View {
    let helper: HelperModel
    let nativeLimit: NativeChargeLimit?
    let isPro: Bool

    @State private var draftLimit: Double = 80
    @State private var editing = false
    @AppStorage(KeyboardAutomation.key) private var keyboard = KeyboardOnBattery.leave.rawValue
    @AppStorage(CalendarReader.key) private var calendarAdvice = false
    @State private var calendarDenied = false

    var body: some View {
        Form {
            if let s = helper.status {
                controls(s)
            } else {
                Section {
                    Label("Charge control helper isn't running.", systemImage: "exclamationmark.triangle")
                    Text("It needs admin rights once to install. Use the setup assistant (menu bar → Settings → General → Run setup again), or in a dev build run `make helper`.")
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

    private func set(_ change: @escaping (inout ChargeConfig) -> Void) {
        Task { await helper.update(change) }
    }

    @ViewBuilder
    private func controls(_ s: HelperStatus) -> some View {
        let c = s.config
        Section {
            Toggle("Limit charging", isOn: Binding(get: { c.limit < 100 }, set: { on in set { $0.limit = on ? 80 : 100 } }))
            if c.limit < 100 {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Stop charging at")
                        Spacer()
                        Text("\(Int(draftLimit))%").monospacedDigit().fontWeight(.semibold)
                    }
                    Slider(value: $draftLimit, in: 20...95, step: 5) { e in
                        editing = e
                        if !e { set { $0.limit = Int(draftLimit) } }
                    }
                }
                if let hold = c.nativeHold, hold == c.limit {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Holds at \(hold)% on the charger")
                            Text("The battery rests while your Mac runs from the charger, using macOS's own Charge Limit.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "powerplug.fill").foregroundStyle(.green) }
                } else {
                HStack {
                    Stepper("Resume charging at \(c.resumeAt)%", value: Binding(
                        get: { c.sailRange }, set: { v in set { $0.sailRange = v } }),
                        in: ChargeConfig.sailRangeRange)
                    .disabled(!isPro)
                    if !isPro { ProBadge() }
                }
                Text("Below 80% macOS can't hold the battery, so Stamina runs on battery down to \(c.resumeAt)% and charges back up.")
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(s.reason).foregroundStyle(s.adapterCut ? .blue : .secondary)
        }

        Section {
            proRow("Heat protection") {
                Toggle("Pause charging when hot", isOn: Binding(
                    get: { c.heatLimit != nil }, set: { on in set { $0.heatLimit = on ? 40 : nil } }))
            }
            if let h = c.heatLimit {
                Stepper("Pause at \(h) °C", value: Binding(get: { h }, set: { v in set { $0.heatLimit = v } }),
                        in: ChargeConfig.heatLimitRange)
                    .disabled(!isPro)
            }
        }

        Section {
            Picker("Low Power Mode", selection: Binding(get: { c.lowPowerAt ?? 0 },
                                                        set: { v in set { $0.lowPowerAt = v == 0 ? nil : v } })) {
                Text("Leave to macOS").tag(0)
                Text("Whenever on battery").tag(100)
                ForEach([50, 30, 20], id: \.self) { Text("On battery below \($0)%").tag($0) }
            }
            Text("Stamina turns it on when the rule applies and off when you plug in. Switching it yourself in the meantime is respected.")
                .font(.caption).foregroundStyle(.secondary)
            if KeyboardBacklight.shared.isAvailable {
                proRow("Keyboard light on battery") {
                    Picker("Keyboard light on battery", selection: $keyboard) {
                        ForEach(KeyboardOnBattery.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                }
            }
        }

        Section {
            proRow("Top-up schedule") {
                Toggle("Charge to 100% before a set time", isOn: Binding(
                    get: { c.topUp != nil },
                    set: { on in set { $0.topUp = on ? .init(weekdays: [2, 3, 4, 5, 6], hour: 9, minute: 0) : nil } }))
            }
            if let t = c.topUp {
                WeekdayPicker(selection: Binding(get: { t.weekdays }, set: { v in set { $0.topUp?.weekdays = v } }))
                    .disabled(!isPro)
                DatePicker("Ready by", selection: Binding(
                    get: { Calendar.current.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: Date()) ?? Date() },
                    set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        set { $0.topUp?.hour = c.hour ?? 9; $0.topUp?.minute = c.minute ?? 0 }
                    }), displayedComponents: .hourAndMinute)
                    .disabled(!isPro)
                Text("Charging starts up to 3 h before, then the normal limit returns an hour after.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            proRow("Calendar") {
                Toggle("Suggest a full charge before trips and long days", isOn: Binding(
                    get: { calendarAdvice },
                    set: { on in
                        if on {
                            Task {
                                calendarAdvice = await CalendarReader.shared.requestAccess()
                                calendarDenied = !calendarAdvice
                            }
                        } else { calendarAdvice = false }
                    }))
            }
            Text(calendarDenied
                 ? "Calendar access is off. Allow Stamina in System Settings → Privacy & Security → Calendars."
                 : "Looks for flights, trips and long events elsewhere in the next 18 hours. Events never leave your Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section {
            proRow("Run on battery while plugged in") {
                if let d = c.dischargeTo {
                    LabeledContent("Discharging to \(d)%") { Button("Stop") { set { $0.dischargeTo = nil } } }
                } else {
                    LabeledContent("Discharge to \(c.limit < 100 ? c.limit : 80)%") {
                        Button("Start") { set { $0.dischargeTo = c.limit < 100 ? c.limit : 80 } }.disabled(!s.pluggedIn)
                    }
                }
            }
            proRow("Calibration") {
                if c.calibration != nil {
                    LabeledContent("Calibration running") { Button("Cancel") { set { $0.calibration = nil } } }
                } else {
                    LabeledContent("Discharge to 15%, charge to 100%, rest 1 h") {
                        Button("Start") { set { $0.calibration = .init() } }.disabled(!s.pluggedIn)
                    }
                }
            }
            proRow("MagSafe light") {
                Picker("MagSafe light", selection: Binding(get: { c.led }, set: { v in set { $0.led = v } })) {
                    Text("Automatic").tag(ChargeConfig.LEDMode.system)
                    Text("Off").tag(ChargeConfig.LEDMode.off)
                }
            }
        }

        if let n = nativeLimit, c.nativeHold == nil {
            Section {
                Text("macOS Charge Limit is set to \(n.limit)% (System Settings → Battery). macOS holds the battery there itself; this app only acts when your limit is lower. Top-ups and calibration above \(n.limit)% need it turned off.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        if let e = s.lastError {
            Text(e).font(.caption).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func proRow<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        if isPro {
            content()
        } else {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                ProBadge()
            }
        }
    }
}

struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols   // index 0 = Sunday
        let order = (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 }
        HStack(spacing: 4) {
            ForEach(order, id: \.self) { i in
                let day = i + 1
                let on = selection.contains(day)
                Button {
                    if on { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(symbols[i])
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)))
                        .foregroundStyle(on ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
