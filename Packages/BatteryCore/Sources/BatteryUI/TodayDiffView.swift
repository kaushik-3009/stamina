import BatteryCore
import SwiftUI

/// "Today vs usual": what changed compared with the previous week.
public struct TodayDiffCard: View {
    let diff: TodayDiff
    public init(diff: TodayDiff) { self.diff = diff }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today vs usual").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if let t = diff.todayWatts, let u = diff.usualWatts {
                    Text("\(Format.watts(t)) vs \(Format.watts(u))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(diff.headline).font(.callout.weight(.semibold))
            if diff.lines.isEmpty {
                Text("Your apps, screen and sleep look like a normal day.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(diff.lines) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: line.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(color(line.direction))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(color(line.direction).opacity(0.15)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.title).font(.callout)
                        Text(line.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.05)))
    }

    func color(_ d: TodayDiff.Direction) -> Color {
        switch d {
        case .more: .orange
        case .less: .green
        case .new: .blue
        }
    }
}
