import Licensing
import SwiftUI

struct LicenseSettingsView: View {
    let license: LicenseModel
    @State private var key = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                LabeledContent("Plan") {
                    Text(license.plan.label).fontWeight(.semibold)
                        .foregroundStyle(license.isPro ? .green : .secondary)
                }
                if case .pro(let l) = license.plan {
                    LabeledContent("Licensed to", value: l.email)
                    Button("Remove license from this Mac") { license.deactivate() }
                }
            }
            if case .pro = license.plan {} else {
                Section("Activate Pro") {
                    TextField("License key", text: $key, prompt: Text("STM1-…"))
                        .font(.system(.body, design: .monospaced))
                    HStack {
                        Button("Activate") { license.activate(key) }
                            .disabled(key.isEmpty)
                            .keyboardShortcut(.defaultAction)
                        Spacer()
                        Button("Buy Pro…") { openURL(LicenseModel.buyURL) }
                    }
                    if let e = license.error {
                        Text(e).font(.caption).foregroundStyle(.red)
                    }
                }
                Section("Pro includes") {
                    ForEach(ProFeature.allCases, id: \.self) { f in
                        Label(f.title, systemImage: "checkmark").font(.callout)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Small lock badge for Pro-only controls.
struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Capsule().fill(.orange.opacity(0.2)))
            .foregroundStyle(.orange)
    }
}
