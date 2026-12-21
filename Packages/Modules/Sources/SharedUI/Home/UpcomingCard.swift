import Core
import SwiftUI

/// Upcoming releases from every calendar source, as a row of posters scrolling sideways.
struct UpcomingCard: View {
    let host: UpcomingHost
    @Environment(\.selectTab) private var selectTab

    var body: some View {
        if !host.neverLoaded { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: "Upcoming", seeAll: { selectTab("calendar") })
            if let events = host.events {
                if events.isEmpty {
                    Text("Nothing in the next \(UpcomingPick.daysAhead) days.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    strip(events)
                }
            } else {
                strip(nil)
            }
        }
    }

    /// The posters, or grey placeholders of the same size before the first answer.
    private func strip(_ events: [CalendarEvent]?) -> some View {
        ScrollView(.horizontal) {
            // A plain stack: at most 20 posters, and a lazy stack nested in Home's lazy column
            // could lay out only the first one.
            HStack(alignment: .top, spacing: 12) {
                if let events {
                    ForEach(events) { event in
                        if let destination = destination(for: event) {
                            NavigationLink(value: destination) { UpcomingTile(event: event) }
                                .buttonStyle(.plain)
                        } else {
                            UpcomingTile(event: event)
                        }
                    }
                } else {
                    ForEach(0..<4, id: \.self) { _ in UpcomingTile(event: nil) }
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
    }

    private func destination(for event: CalendarEvent) -> CalendarDestination? {
        event.mediaID.map { CalendarDestination(kindID: event.kindID, instanceID: event.instanceID, mediaID: $0) }
    }

}

/// One poster on Home's Upcoming and Recently Added rows: the poster, the title, a line
/// (episode, or how many landed) and the day. Nil fields show as placeholders.
struct HomePosterTile: View {
    let poster: ImageSource?
    let title: String?
    let subtitle: String?
    let day: String?
    var downloaded = false
    var placeholder = false
    private static let width: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                PosterView(source: poster, width: Self.width)
                if downloaded {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .font(.title3)
                        .padding(6)
                        .accessibilityLabel("Downloaded")
                }
            }
            Text(title ?? "Title")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            Group {
                Text(subtitle ?? " ")
                Text(day ?? "Day")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(width: Self.width, alignment: .leading)
        .redacted(reason: placeholder ? .placeholder : [])
        .accessibilityElement(children: .combine)
    }
}

/// One poster on the Upcoming strip.
private struct UpcomingTile: View {
    let event: CalendarEvent?

    var body: some View {
        HomePosterTile(
            poster: event?.poster, title: event?.title,
            subtitle: event.map { $0.subtitle ?? $0.detail ?? " " } ?? "Episode",
            day: event.map { UpcomingPick.dayLabel(for: $0.date, now: .now, calendar: .current) },
            downloaded: event?.hasFile == true, placeholder: event == nil
        )
    }
}
