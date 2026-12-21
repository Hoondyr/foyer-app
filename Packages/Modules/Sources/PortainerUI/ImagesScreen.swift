import Core
import PortainerCore
import SharedUI
import SwiftUI
import UIKit

/// One environment's images: which are unused, Pull Image, Remove and Remove Unused.
struct ImagesScreen: View {
    let env: Int
    let webBase: URL?
    /// The Portainer server, so a pull can mark the last update check stale.
    let server: UUID?

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @State private var model: ImagesModel
    @State private var pulling = false
    @State private var removing: ImageRow?
    @State private var confirmPrune = false

    init(env: Int, client: any PortainerServicing, webBase: URL?, server: UUID? = nil) {
        self.env = env
        self.webBase = webBase
        self.server = server
        _model = State(initialValue: ImagesModel(env: env, client: client))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Images", emptySystemImage: "opticaldisc") {
            await model.load()
        } content: { rows in
            List {
                if let summary = summary(rows) {
                    Section { Text(summary).font(.footnote).foregroundStyle(.secondary) }
                }
                if model.visibleRows.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                }
                ForEach(model.visibleRows) { row in
                    ImageRowView(row: row)
                        .contextMenu {
                            Button("Copy Name", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = row.image.tags.first ?? row.image.id
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
                        }
                    .confirmationDialog(
                        "Remove \(row.image.tags.first ?? row.image.shortID)?", isPresented: Binding(get: { removing?.id == row.id }, set: { if !$0, removing?.id == row.id { removing = nil } }),
                        titleVisibility: .visible, presenting: removing
                    ) { row in
                        Button("Remove", role: .destructive) {
                            Task {
                                await feedback.run("Removing \(row.title)", success: "Removed \(row.title)") { () async throws(APIError) in
                                    try await model.remove(row)
                                }
                            }
                        }
                    } message: { row in
                        Text(row.isUnused ? "The image will be deleted from this machine." : "Used by \(row.usedBy.formatted()). Docker refuses to remove an image a container uses.")
                    }
                }
            }
        }
        .navigationTitle("Images")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Image name")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Pull Image", systemImage: "arrow.down.circle") { pulling = true }
            }
            ToolbarItem(placement: .primaryAction) {
                MoreMenu {
                    Button("Remove Unused", systemImage: "trash", role: .destructive) { confirmPrune = true }
                    if let page = PortainerPages.url(webBase, env: env, page: "images") {
                        Button("Open in Portainer", systemImage: "safari") { openURL(page) }
                    }
                }
                .confirmationDialog("Remove unused images?", isPresented: $confirmPrune, titleVisibility: .visible) {
                    Button("Remove Unused", role: .destructive) {
                        Task {
                            feedback.begin("Removing unused images")
                            do throws(APIError) {
                                let result = try await model.pruneUnused()
                                feedback.succeed(PortainerPages.pruned(result, noun: "image"))
                            } catch {
                                if error != .cancelled { feedback.fail(error) } else { feedback.dismiss() }
                            }
                        }
                    }
                } message: {
                    Text("Deletes every image no container uses, including tagged ones.")
                }
            }
        }
        .sheet(isPresented: $pulling) {
            PullImageSheet { reference in
                Task {
                    let pulled = await feedback.run("Pulling \(reference)", success: "Pulled \(reference)") { () async throws(APIError) in
                        try await model.pull(reference)
                    }
                    if pulled, let server { ImageUpdateCache.shared.markStale(server: server, env: env) }
                }
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private func summary(_ rows: [ImageRow]) -> String? {
        guard !rows.isEmpty else { return nil }
        let unused = rows.filter(\.isUnused)
        let total = rows.reduce(Int64(0)) { $0 + $1.image.size }
        let unusedSize = unused.reduce(Int64(0)) { $0 + $1.image.size }
        let count = rows.count == 1 ? "1 image" : "\(rows.count) images"
        let size = PortainerFormat.bytes(Double(total))
        return unused.isEmpty ? "\(count), \(size)" : "\(count), \(size) · \(unused.count) unused, \(PortainerFormat.bytes(Double(unusedSize)))"
    }
}

/// First tag (or "Untagged" and the short id), size, age and whether it's used.
struct ImageRowView: View {
    let row: ImageRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title)
                .lineLimit(2)
            Text(details)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(row.isUnused ? "Unused" : "Used by \(row.usedBy.formatted())")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
    }

    private var details: String {
        var parts: [String] = []
        if row.image.tags.isEmpty { parts.append(row.image.shortID) }
        parts.append(PortainerFormat.bytes(Double(row.image.size)))
        if let created = row.image.created { parts.append(created.formatted(.relative(presentation: .named))) }
        if row.image.tags.count > 1 { parts.append("\(row.image.tags.count) tags") }
        return parts.joined(separator: " · ")
    }
}

/// Asks for an image name, then hands it back; the pull runs in the banner.
struct PullImageSheet: View {
    let pull: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reference = ""
    @FocusState private var focused: Bool

    private var trimmed: String { reference.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("nginx:latest", text: $reference)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(submit)
                } header: {
                    Text("Image")
                } footer: {
                    Text("A name with an optional tag, such as lscr.io/linuxserver/sonarr:latest. No tag means latest.")
                }
            }
            .navigationTitle("Pull Image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pull", action: submit).disabled(trimmed.isEmpty || trimmed.contains(" "))
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    private func submit() {
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return }
        pull(trimmed)
        dismiss()
    }
}

/// Portainer web pages for one environment, and prune messages.
enum PortainerPages {
    static func url(_ webBase: URL?, env: Int, page: String) -> URL? {
        guard let webBase else { return nil }
        return WebLink(title: "Portainer", path: "#!/\(env)/docker/\(page)", systemImage: "safari").url(base: webBase)
    }

    static func pruned(_ result: PruneResult, noun: String) -> String {
        guard result.count > 0 else { return "No unused \(noun)s" }
        let what = result.count == 1 ? "1 \(noun)" : "\(result.count) \(noun)s"
        return result.reclaimed > 0 ? "Removed \(what), freed \(PortainerFormat.bytes(Double(result.reclaimed)))" : "Removed \(what)"
    }
}
