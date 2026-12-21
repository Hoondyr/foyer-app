import Core
import SwiftUI

/// The context-menu preview card for a series or movie.
public struct MediaPreview: View {
    private let title: String
    private let subtitle: String
    private let overview: String?
    private let poster: ImageSource?

    public init(title: String, subtitle: String, overview: String?, poster: ImageSource?) {
        self.title = title
        self.subtitle = subtitle
        self.overview = overview
        self.poster = poster
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            PosterView(source: poster, width: 110)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title3.bold())
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                if let overview {
                    Text(overview).font(.footnote).lineLimit(8)
                }
            }
        }
        .padding()
        .frame(width: 340, alignment: .leading)
    }
}
