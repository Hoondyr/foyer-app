import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Opens the rename sheet with a fresh preview.
public struct RenameRequest: Identifiable {
    public let id = UUID()
    public let model: RenameModel

    @MainActor
    public init(load: @escaping @Sendable () async throws(APIError) -> [RenamePreview]) {
        model = RenameModel(load: load)
    }
}

/// The server's rename preview: each file's current name and new name, all checked to start with.
public struct RenameFilesSheet: View {
    @State private var model: RenameModel
    let rename: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(model: RenameModel, rename: @escaping ([Int]) -> Void) {
        _model = State(initialValue: model)
        self.rename = rename
    }

    public var body: some View {
        NavigationStack {
            LoadableView(model.previews, isEmpty: { $0.isEmpty }, emptyTitle: "Nothing to Rename", emptySystemImage: "checkmark.circle", retry: { await model.load() }) { previews in
                List(previews) { preview in
                    Button {
                        model.toggle(preview.id)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: model.selected.contains(preview.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(model.selected.contains(preview.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preview.displayNames.existing)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .strikethrough()
                                Text(preview.displayNames.new)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copy New Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = preview.newPath }
                    }
                }
                .navigationSubtitle("\(model.selected.count) of \(previews.count) selected")
            }
            .navigationTitle("Rename Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                if let previews = model.previews.value, !previews.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Rename") {
                            rename(model.selectedIDs)
                            dismiss()
                        }
                        .disabled(model.selected.isEmpty)
                        .accessibilityLabel(model.buttonTitle)
                    }
                }
            }
            .task {
                guard case .idle = model.previews else { return }
                await model.load()
            }
        }
    }
}
