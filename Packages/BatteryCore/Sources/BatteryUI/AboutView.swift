import SwiftUI

/// Version, licence and where the source lives.
struct AboutView: View {
    static let repo = URL(string: "https://github.com/kaushik-3009/stamina")!
    @Environment(\.openURL) private var openURL

    var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return b.map { "\(v) (\($0))" } ?? v
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: version)
                LabeledContent("Licence", value: "MIT")
            } footer: {
                Text("Stamina is free and open source. Every feature is included, nothing is sent anywhere, and the code that runs with root rights is there for anyone to read.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("View the source on GitHub") { openURL(Self.repo) }
                Button("Report a problem or suggest an idea") { openURL(Self.repo.appending(path: "issues/new")) }
            }
        }
    }
}
