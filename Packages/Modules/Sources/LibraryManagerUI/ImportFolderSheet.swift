import Core
import Foundation
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Manual import from any folder on the server, as in the web UI's Wanted → Missing:
/// type or browse to a folder, then pick the files (Interactive Import) or let the server
/// import everything it can (Import Automatically, which hardlinks or copies).
public struct ImportFolderSheet: View {
    let serviceName: String
    let makeImporter: @Sendable () async throws(APIError) -> any ManualImporting
    let onImported: @MainActor () -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var storedFolders: Data
    @State private var path = ""
    @State private var browsePath = ""
    @State private var importer: (any ManualImporting)?
    @State private var listing: Loadable<FolderListing> = .idle
    @State private var interactiveFolder: InteractiveFolder?
    @State private var confirmAutomatic = false
    /// Bumped by Try Again, so a retry runs in the same task as browsing and can't race it.
    @State private var browseAttempt = 0

    private struct BrowseKey: Hashable {
        let path: String
        let attempt: Int
    }

    private struct InteractiveFolder: Identifiable, Hashable {
        let path: String
        var id: String { path }
    }

    /// - Parameter instanceID: Recent and favourite folders are kept for each server.
    public init(
        serviceName: String,
        instanceID: UUID,
        onImported: @escaping @MainActor () -> Void,
        makeImporter: @escaping @Sendable () async throws(APIError) -> any ManualImporting
    ) {
        self.serviceName = serviceName
        self.onImported = onImported
        self.makeImporter = makeImporter
        _storedFolders = AppStorage(wrappedValue: Data(), "importFolders.\(instanceID.uuidString)")
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Path on the server", text: $path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { browsePath = path }
                }
                if !folders.favorites.isEmpty {
                    Section("Favourites") {
                        ForEach(folders.favorites, id: \.self) { folder in
                            folderButton(folder, detail: nil)
                        }
                    }
                }
                if !folders.recent.isEmpty {
                    Section("Recent") {
                        ForEach(folders.recent, id: \.path) { recent in
                            folderButton(recent.path, detail: recent.lastUsed.formatted(.relative(presentation: .named)))
                        }
                    }
                }
                Section(browsePath.isEmpty ? "Browse" : "Browse \(browsePath)") {
                    browseRows
                }
            }
            .navigationTitle("Manual Import")
            .navigationBarTitleDisplayMode(.inline)
            // Interactive Import is pushed in this sheet, not a second sheet on top, so Back returns
            // to the folders. Starting an import closes the whole sheet; the banner follows it.
            .navigationDestination(item: $interactiveFolder) { folder in
                ManualImportScreen(
                    title: Self.folderName(folder.path), source: .folder(folder.path), isPushed: true,
                    onStarted: { dismiss() }, onImported: onImported, makeImporter: makeImporter
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) { importMenu }
            }
        }
        .task(id: BrowseKey(path: browsePath, attempt: browseAttempt)) { await browse() }
    }

    // MARK: Browse

    @ViewBuilder private var browseRows: some View {
        switch listing {
        case .idle, .loading(previous: .none):
            ProgressView().frame(maxWidth: .infinity)
        case let .failed(error, previous: .none):
            VStack(alignment: .leading, spacing: 4) {
                Text("Couldn't Load Folder").font(.subheadline.weight(.semibold))
                Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
                Button("Try Again") { browseAttempt += 1 }
                    .buttonStyle(.borderless)
            }
        default:
            if let listing = listing.value {
                if let parent = listing.parent {
                    Button { open(parent) } label: {
                        Label("..", systemImage: "arrow.turn.left.up")
                    }
                }
                if listing.folders.isEmpty {
                    Text("No folders here").foregroundStyle(.secondary)
                }
                ForEach(listing.folders, id: \.path) { folder in
                    Button { open(folder.path) } label: {
                        Label(folder.name, systemImage: "folder")
                    }
                    .contextMenu { favoriteButton(folder.path) }
                }
            }
        }
    }

    private func folderButton(_ folder: String, detail: String?) -> some View {
        Button { open(folder) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(folder).lineLimit(2)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            favoriteButton(folder)
            if folders.isRecent(folder) {
                Button("Remove from Recent", systemImage: "clock.badge.xmark", role: .destructive) {
                    update { $0.removeRecent(folder) }
                }
            }
        }
    }

    private func favoriteButton(_ folder: String) -> some View {
        let isFavorite = folders.isFavorite(folder)
        return Button(isFavorite ? "Remove from Favourites" : "Add to Favourites", systemImage: isFavorite ? "star.slash" : "star") {
            update { $0.toggleFavorite(folder) }
        }
    }

    private func open(_ folder: String) {
        path = folder
        browsePath = folder
    }

    private func browse() async {
        if importer == nil {
            do throws(APIError) {
                importer = try await makeImporter()
            } catch {
                listing = .failed(error, previous: nil)
                return
            }
        }
        guard let importer else { return }
        listing = .loading(previous: nil)
        do throws(APIError) {
            let folders = try await importer.folders(in: browsePath)
            listing = .loaded(folders)
        } catch {
            if error == .cancelled || Task.isCancelled { return }
            listing = .failed(error, previous: nil)
        }
    }

    // MARK: Import

    private var trimmedPath: String { path.trimmingCharacters(in: .whitespaces) }

    /// Top-right Import, like Manual Import's: pick the files, or let the server import them all.
    private var importMenu: some View {
        Menu {
            Button("Interactive Import", systemImage: "tray.and.arrow.down") {
                remember(trimmedPath)
                interactiveFolder = InteractiveFolder(path: trimmedPath)
            }
            Button("Import Automatically", systemImage: "wand.and.sparkles") { confirmAutomatic = true }
        } label: {
            Text("Import")
        }
        .disabled(trimmedPath.isEmpty)
        // Hung on the button, so the question points at it rather than the top of the sheet.
        .confirmationDialog("Import everything in this folder?", isPresented: $confirmAutomatic, titleVisibility: .visible) {
            Button("Import Automatically") { startAutomaticImport() }
        } message: {
            Text("\(trimmedPath)\n\n\(serviceName) imports every file it can match, hardlinking or copying it into your library.")
        }
    }

    private func startAutomaticImport() {
        let folder = trimmedPath
        remember(folder)
        let name = Self.folderName(folder)
        let makeImporter = makeImporter
        let onImported = onImported
        let feedback = feedback
        dismiss()
        Task {
            let importer: any ManualImporting
            do throws(APIError) {
                importer = try await makeImporter()
            } catch {
                feedback.fail(error)
                return
            }
            let started = await feedback.command(
                .automaticImport(name),
                start: { () async throws(APIError) -> Int? in try await importer.importAutomatically(folder: folder) },
                status: { id async throws(APIError) in try await importer.commandStatus(id: id) }
            )
            if started { onImported() }
        }
    }

    // MARK: Saved folders

    private var folders: ImportFolders {
        (try? JSONDecoder().decode(ImportFolders.self, from: storedFolders)) ?? ImportFolders()
    }

    private func update(_ change: (inout ImportFolders) -> Void) {
        var folders = folders
        change(&folders)
        storedFolders = (try? JSONEncoder().encode(folders)) ?? storedFolders
    }

    private func remember(_ folder: String) {
        update { $0.used(folder, at: .now) }
    }

    /// "/downloads/complete/Dune/" → "Dune".
    static func folderName(_ folder: String) -> String {
        let parts = folder.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.last.map(String.init) ?? folder
    }
}
