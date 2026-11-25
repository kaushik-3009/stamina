import BatteryCore
import SwiftUI

// MARK: - Limit savings

/// "What your limit saved": time held below full on the charger, and a rough
/// estimate of the battery health that spares.
struct LimitSavingsCard: View {
    let savings: LimitSavings?
    let limit: Int

    var body: some View {
        Card("What your limit saved") {
            if let s = savings, s.heldHours >= 1 {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Figure(value: hours(s.heldHours), label: "held below full on the charger")
                    if s.healthSavedPerYear >= 0.05 {
                        Figure(value: String(format: "≈ %.1f%%", s.healthSavedPerYear), label: "battery health spared a year")
                    }
                }
                ShareBar(share: s.heldShare)
                Text(caption(s))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(limit < 100
                     ? "Shows up after some time on the charger at your \(limit)% limit."
                     : "Set a charge limit and this shows how much wear it saves.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    func caption(_ s: LimitSavings) -> String {
        let span = s.days >= 29 ? "the last 30 days" : "the last \(Int(s.days.rounded(.up))) days"
        var t = "Over \(span), the battery rested around \(Int(s.heldPercent.rounded()))% for \(Int((s.heldShare * 100).rounded()))% of the time it was plugged in"
        t += s.fullHours >= 1 ? ", and sat full for \(hours(s.fullHours))." : "."
        return t + " Health estimate from lithium-ion storage tests: batteries kept full age about twice as fast as ones kept near half."
    }

    func hours(_ h: Double) -> String { h >= 48 ? String(format: "%.0f days", h / 24) : "\(Int(h.rounded())) h" }
}

struct Figure: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Plugged-in time: held below full (teal) vs at full (orange).
struct ShareBar: View {
    let share: Double
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                Capsule().fill(.teal).frame(width: max(4, g.size.width * share))
                Capsule().fill(.orange.opacity(0.7))
            }
        }
        .frame(height: 8)
    }
}

/// One line for the popover.
struct SavingsLine: View {
    let savings: LimitSavings
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield").foregroundStyle(.teal).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text("Held below full for \(LimitSavingsCard(savings: savings, limit: 80).hours(savings.heldHours))")
                    .font(.callout)
                Text(savings.healthSavedPerYear >= 0.05
                     ? String(format: "Last %d days · about %.1f%% health spared a year", Int(savings.days.rounded(.up)), savings.healthSavedPerYear)
                     : "Last \(Int(savings.days.rounded(.up))) days on the charger")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Weekly digest

struct WeeklyDigestCard: View {
    let digest: WeeklyDigest?
    let historyDays: Double

    var body: some View {
        Card("Your week") {
            if let d = digest {
                Text(d.headline).font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(d.lines, id: \.self) { line in
                        Label(line, systemImage: "circle.fill")
                            .labelStyle(DotLabel())
                            .font(.callout)
                    }
                }
                if let w = d.drainWatts {
                    Text("\(String(format: "%.0f", d.batteryHours)) h on battery, averaging \(Format.watts(w)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                let left = max(1, Int((7 - historyDays).rounded(.up)))
                Text("Your first weekly summary arrives after a week of use (\(left) day\(left == 1 ? "" : "s") to go).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            configuration.title
        }
    }
}

/// Compact digest for the popover's History tab.
struct DigestSummary: View {
    let digest: WeeklyDigest
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("This week")
            Text(digest.headline).font(.callout.weight(.medium))
            ForEach(digest.lines.prefix(3), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
