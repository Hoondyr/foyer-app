import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// Every track file of an artist, grouped by album (newest first), with Select mode for bulk
/// edit and delete. Copied from the series Files screen, albums for seasons.
struct ArtistFilesScreen: View {
    let session: LidarrSession
    let title: String
    let onChange: () -> Void

    @State private var model: ArtistFilesModel
    @State private var bulkPrompt: FileDeletePrompt?
    @State private var editRequest: FileEditRequest?
    @State private var successTick = 0
    @Environment(FeedbackCenter.self) private var feedback

    init(artistID: Int, session: LidarrSession, title: String, onChange: @escaping () -> Void) {
        self.session = session
        self.title = title
        self.onChange = onChange
        _model = State(initialValue: ArtistFilesModel(artistID: artistID, client: session.client))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Files", retry: { await model.load() }) { groups in
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            row(file)
                        }
                    } header: {
                        Text(sectionTitle(group))
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .refreshable { await model.load() }
        .navigationTitle(title)
        .navigationSubtitle(model.selection.isSelecting ? "\(model.selection.ids.count) selected" : "")
        // The slim Edit / Delete bar takes the tab bar's place while selecting, as in Photos.
        .toolbar(model.selection.isSelecting ? .hidden : .automatic, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.selection.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    let all = model.allFiles.map(\.id)
                    Button(model.selection.ids.count == all.count ? "Deselect All" : "Select All") {
                        if model.selection.ids.count == all.count { model.selection.ids = [] } else { model.selection.selectAll(all) }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Edit \(model.selection.ids.count)", systemImage: "pencil") { editRequest = FileEditRequest(files: selectedFiles) }
                        .disabled(model.selection.ids.count == 0)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    BulkDeleteButton(count: model.selection.ids.count) { bulkPrompt = FileDeletePrompt(files: selectedFiles) }
                        .fileDeleteConfirmation($bulkPrompt) { ids in Task { await delete(ids) } }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Done") { withAnimation { model.selection.end() } }
                }
            } else if !model.allFiles.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Select", systemImage: "checkmark.circle") { withAnimation { model.selection.isSelecting = true } }
                }
            }
        }
        .sheet(item: $editRequest) { request in
            FileEditForm(files: request.files, source: session.client, showsReleaseType: false, showsLanguages: false) { edit in
                await save(edit, ids: request.files.map(\.id))
            }
        }
        .sensoryFeedback(.success, trigger: successTick)
        .task { if case .idle = model.state { await model.load() } }
        .onDisappear { model.selection.end() }
    }

    @ViewBuilder
    private func row(_ file: MediaFile) -> some View {
        if model.selection.isSelecting {
            Button {
                model.selection.toggle(file.id)
            } label: {
                FileCard(file: file, episodes: nil, isSelecting: true, isSelected: model.selection.ids.contains(file.id))
            }
            .buttonStyle(.plain)
        } else {
            TrackFileRow(file: file, label: nil, edit: { editRequest = FileEditRequest(files: [file]) }) { ids in Task { await delete(ids) } }
        }
    }

    private var selectedFiles: [MediaFile] {
        model.allFiles.filter { model.selection.ids.contains($0.id) }
    }

    private func sectionTitle(_ group: ArtistFilesModel.AlbumFiles) -> String {
        let count = group.files.count == 1 ? "1 file" : "\(group.files.count) files"
        let size = group.files.reduce(Int64(0)) { $0 + $1.size }
        return "\(group.title) · \(count) · \(size.formatted(.byteCount(style: .file)))"
    }

    private func save(_ edit: FileEdit, ids: [Int]) async -> Bool {
        feedback.tap()
        model.lastActionError = nil
        if await model.updateFiles(ids: ids, edit) {
            feedback.succeed(ids.count == 1 ? "Saved file" : "Saved \(ids.count) files")
            return true
        }
        if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
        return false
    }

    private func delete(_ ids: [Int]) async {
        feedback.tap()
        model.lastActionError = nil
        if await model.deleteFiles(ids: ids) {
            successTick += 1
            onChange()
        } else if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
    }
}
