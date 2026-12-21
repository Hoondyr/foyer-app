import Core
import LibraryManagerCore
import SwiftUI

/// One file on disk with what the server knows about it.
public struct FileCard: View {
    let file: MediaFile
    let episodes: String?
    let isSelecting: Bool
    let isSelected: Bool

    public init(file: MediaFile, episodes: String?, isSelecting: Bool = false, isSelected: Bool = false) {
        self.file = file
        self.episodes = episodes
        self.isSelecting = isSelecting
        self.isSelected = isSelected
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    if let episodes {
                        Text(episodes).font(.subheadline.weight(.semibold))
                    }
                    Text(FileText.quality(file))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                Text(fileName)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.middle)

                FileFormatChips(file: file)

                if let details = detailsLine {
                    Text(details).font(.caption).foregroundStyle(.secondary)
                }
                if let media = FileText.mediaLine(file.mediaInfo) {
                    Text(media).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
    }

    /// Lidarr track files have no relative path, so show the file's own name.
    private var fileName: String {
        if let relative = file.relativePath { return relative }
        if let path = file.path, let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last {
            return String(name)
        }
        return "File \(file.id)"
    }

    private var detailsLine: String? {
        let parts: [String?] = [
            file.releaseType?.title,
            file.languages.isEmpty ? nil : file.languages.joined(separator: ", "),
            file.releaseGroup,
            file.size > 0 ? file.size.formatted(.byteCount(style: .file)) : nil,
            file.dateAdded.map { "Added \($0.formatted(date: .abbreviated, time: .omitted))" },
        ]
        let present = parts.compactMap { $0 }
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }
}

/// Custom formats as chips, followed by the score.
struct FileFormatChips: View {
    let file: MediaFile

    var body: some View {
        if FileText.showsScore(file) {
            ChipFlow(spacing: 4) {
                ForEach(file.customFormats, id: \.self) { name in
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
                Text(FileText.score(file.customFormatScore))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(scoreColor)
                    .background(scoreColor.opacity(0.15), in: Capsule())
            }
        }
    }

    private var scoreColor: Color {
        if file.customFormatScore > 0 { return .green }
        if file.customFormatScore < 0 { return .red }
        return .secondary
    }
}

/// Lays chips out in rows, wrapping when a row is full.
struct ChipFlow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = fitted(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// A chip's natural size, but never wider than the row, so a long name truncates instead of overflowing.
    private func fitted(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard width.isFinite, natural.width > width else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = fitted(subviews[index], width: width)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
