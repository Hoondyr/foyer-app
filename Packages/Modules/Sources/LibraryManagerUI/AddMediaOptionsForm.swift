import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Quality profile, root folder, monitoring and search toggles, plus a slot for
/// service-specific fields (Sonarr's monitor mode, Radarr's minimum availability).
public struct AddMediaOptionsForm<Extra: View>: View {
    @Bindable private var model: AddMediaOptionsModel
    private let extra: Extra

    public init(model: AddMediaOptionsModel, @ViewBuilder extra: () -> Extra) {
        self.model = model
        self.extra = extra()
    }

    public var body: some View {
        Section {
            if model.isLoading, model.profiles.isEmpty {
                HStack { Text("Loading Options"); Spacer(); ProgressView() }
            } else if let error = model.error {
                VStack(alignment: .leading, spacing: 8) {
                    Label(error.userMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Button("Try Again") { Task { await model.load() } }
                }
            } else {
                Picker("Quality Profile", selection: $model.selectedProfileID) {
                    ForEach(model.profiles) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Root Folder", selection: $model.selectedFolderPath) {
                    ForEach(model.folders) { folder in
                        VStack(alignment: .leading) {
                            Text(folder.path)
                            if let free = folder.freeSpace {
                                Text("\(free.formatted(.byteCount(style: .file))) free")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(Optional(folder.path))
                    }
                }
                .pickerStyle(.navigationLink)
            }
        }
        Section {
            extra
            Toggle("Monitored", isOn: $model.monitored)
            Toggle("Start Search Now", isOn: $model.searchNow)
        }
    }
}
