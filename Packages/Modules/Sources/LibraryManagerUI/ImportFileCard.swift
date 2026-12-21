import LibraryManagerCore
import SwiftUI

/// One file in the manual import list: a checkbox, what it is matched to, and any problems.
struct ImportFileCard: View {
    let file: ManualImportFile
    let kind: ImportKind
    let isSelected: Bool
    let toggle: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: toggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    // 44-point tap area without widening the icon column.
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isSelected ? "Deselect \(file.relativePath)" : "Select \(file.relativePath)")

            VStack(alignment: .leading, spacing: 2) {
                Text(file.relativePath)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(file.matchLine(kind))
                    .font(.subheadline)
                    .foregroundStyle(file.mediaID == nil ? .orange : .primary)
                Text(details)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(file.rejections, id: \.self) { reason in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "xmark.octagon")
                        Text(reason)
                    }
                    .font(.footnote)
                    .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: edit)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Edit this file")
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil", action: edit)
            Button(isSelected ? "Deselect" : "Select", systemImage: isSelected ? "circle" : "checkmark.circle", action: toggle)
        }
    }

    private var details: String {
        var parts = [file.qualityName]
        let languages = file.languageNames
        if !languages.isEmpty { parts.append(languages.joined(separator: ", ")) }
        if let group = file.releaseGroup { parts.append(group) }
        if file.size > 0 { parts.append(file.size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }
}
