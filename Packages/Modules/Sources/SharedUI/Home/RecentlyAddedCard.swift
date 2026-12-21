import Core
import SwiftUI

/// What landed in the library this week, as a row of posters like Upcoming.
/// See All opens Activity's history filtered to Imported. Hidden when nothing
/// landed.
struct RecentlyAddedCard: View {
    let host: RecentHost
    @Environment(\.selectTab) private var selectTab

    var body: some View {
        if !host.neverLoaded, host.entries?.isEmpty != true {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Recently Added", seeAll: openHistory)
                ScrollView(.horizontal) {
                    // A plain stack, as on Upcoming: at most 20 posters.
                    HStack(alignment: .top, spacing: 12) {
                        if let entries = host.entries {
                            ForEach(entries) { entry in
                                if let destination = destination(for: entry.item) {
                                    NavigationLink(value: destination) { tile(entry) }
                                        .buttonStyle(.plain)
                                } else {
                                    tile(entry)
                                }
                            }
                        } else {
                            ForEach(0..<4, id: \.self) { _ in
                                HomePosterTile(poster: nil, title: nil, subtitle: "Episode", day: nil, placeholder: true)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -16)
            }
        }
    }

    private func tile(_ entry: RecentEntry) -> some View {
        HomePosterTile(
            poster: entry.item.poster, title: entry.item.mediaTitle, subtitle: entry.subtitle,
            day: RecentPick.dayLabel(for: entry.item.date, now: .now, calendar: .current)
        )
    }

    private func destination(for item: HistoryItem) -> CalendarDestination? {
        item.mediaID.map { CalendarDestination(kindID: item.kindID, instanceID: item.instanceID, mediaID: $0) }
    }

    private func openHistory() {
        UserDefaults.standard.set("history", forKey: "activity.segment")
        UserDefaults.standard.set(HistoryFilter.imported.rawValue, forKey: "history.filter")
        selectTab("activity")
    }
}
