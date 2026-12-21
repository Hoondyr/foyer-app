import Core
import SwiftUI

/// The live queue from every server: the first three items, downloading ones first.
/// Managing downloads stays in Activity; a tap goes there.
struct DownloadingCard: View {
    let host: QueueHost
    @Environment(\.selectTab) private var selectTab

    var body: some View {
        if let glance = host.glance, glance.total > 0 {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Downloading (\(glance.total))", seeAll: openActivity)
                VStack(spacing: 0) {
                    ForEach(Array(glance.rows.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Button(action: openActivity) { DownloadGlanceRow(item: item) }
                            .buttonStyle(.plain)
                    }
                }
                .foyerCard()
            }
        }
    }

    private func openActivity() {
        UserDefaults.standard.set("queue", forKey: "activity.segment")
        selectTab("activity")
    }

}

/// A queue item as one compact row: title, progress in Activity's colour, status and percent.
private struct DownloadGlanceRow: View {
    let item: ActivityItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(.subheadline).lineLimit(1)
                Spacer(minLength: 8)
                Text(item.progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ProgressView(value: item.progress)
                .tint(item.status.color)
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var statusLine: String {
        var parts = [item.status.label]
        if let timeLeft = item.timeLeft, item.status == .downloading {
            parts.append("\(timeLeft.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))) left")
        }
        return parts.joined(separator: " · ")
    }
}
