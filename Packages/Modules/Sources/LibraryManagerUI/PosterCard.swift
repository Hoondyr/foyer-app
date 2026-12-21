import Core
import SharedUI
import SwiftUI

/// A library item as a card in the grid: the poster, the title on one line and one status line.
/// In Select mode a tick circle sits on the poster's top-right corner.
public struct PosterCard<Status: View>: View {
    let poster: ImageSource?
    let title: String
    let monitored: Bool
    /// nil when not selecting.
    let isSelected: Bool?
    let status: Status

    public init(poster: ImageSource?, title: String, monitored: Bool, isSelected: Bool?, @ViewBuilder status: () -> Status) {
        self.poster = poster
        self.title = title
        self.monitored = monitored
        self.isSelected = isSelected
        self.status = status()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterView(source: poster)
                .overlay(alignment: .bottomLeading) {
                    if !monitored {
                        Image(systemName: "bookmark.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.6), in: Circle())
                            .padding(4)
                            .accessibilityLabel("Not monitored")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let isSelected {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(AnyShapeStyle(Color.white), isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.black.opacity(0.4)))
                            .shadow(radius: 2)
                            .padding(4)
                            // The card carries the selected trait instead.
                            .accessibilityHidden(true)
                    }
                }
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            status
                .font(.caption2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
    }
}

/// The grid's columns: as many cards at least 105 points wide as fit, three on an iPhone.
public let posterGridColumns = [GridItem(.adaptive(minimum: 105), spacing: 12)]
