import Core
import SeerrCore
import SharedUI
import SwiftUI

/// Requests a movie, or chosen seasons of a show. Server, profile and folders start on
/// Seerr's defaults and go out only when changed.
struct RequestSheet: View {
    let model: SeerrTitleModel
    @State var draft: SeerrRequestDraft

    @Environment(\.dismiss) private var dismiss
    @Environment(FeedbackCenter.self) private var feedback
    @State private var options: SeerrArrOptions?
    @State private var start: SeerrRequestDraft?
    @State private var confirmingDiscard = false

    private var title: SeerrTitle? { model.title.value }
    private var isTV: Bool { title?.id.type == .tv }
    private var requestable: [Int] { model.requestable(is4k: draft.is4k) }
    private var servers: [SeerrArrServer] { model.servers.filter { $0.is4k == draft.is4k } }
    private var changed: Bool { start.map { $0 != draft } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if isTV {
                    Section("Seasons") {
                        Button(draft.seasons.count == requestable.count ? "Deselect All" : "Select All",
                               systemImage: draft.seasons.count == requestable.count ? "circle" : "checkmark.circle") {
                            draft.seasons = draft.seasons.count == requestable.count ? [] : Set(requestable)
                        }
                        ForEach(requestable, id: \.self) { number in
                            Toggle(seasonName(number), isOn: Binding(
                                get: { draft.seasons.contains(number) },
                                set: { on in if on { draft.seasons.insert(number) } else { draft.seasons.remove(number) } }
                            ))
                        }
                    }
                }
                if !servers.isEmpty {
                    Section("Advanced") {
                        if servers.count > 1 {
                            Picker("Server", selection: Binding(get: { draft.server?.id ?? -1 }, set: { id in
                                if let server = servers.first(where: { $0.id == id }) { draft.choose(server) }
                            })) {
                                ForEach(servers) { Text($0.name).tag($0.id) }
                            }
                        }
                        if let options {
                            Picker("Quality Profile", selection: $draft.profileID) {
                                ForEach(options.profiles) { Text($0.name).tag(Int?.some($0.id)) }
                            }
                            Picker("Root Folder", selection: $draft.rootFolder) {
                                ForEach(options.rootFolders, id: \.self) { Text($0).tag(String?.some($0)) }
                            }
                            if isTV, !options.languageProfiles.isEmpty {
                                Picker("Language Profile", selection: $draft.languageProfileID) {
                                    ForEach(options.languageProfiles) { Text($0.name).tag(Int?.some($0.id)) }
                                }
                            }
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle(draft.is4k ? "Request in 4K" : "Request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) {
                        if changed { confirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard this request?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Request") { Task { await send() } }
                        .disabled((isTV && draft.seasons.isEmpty) || model.sending)
                }
            }
            .interactiveDismissDisabled(changed)
            .task(id: draft.server?.id) { await loadOptions() }
            .onAppear { if start == nil { start = draft } }
        }
        .feedbackBanner()
    }

    private func seasonName(_ number: Int) -> String {
        title?.seasons.first { $0.seasonNumber == number }?.name ?? "Season \(number)"
    }

    private func loadOptions() async {
        guard let server = draft.server, let type = title?.id.type else { return }
        options = nil
        let client = model.server.client
        if let found = try? await client.arrOptions(type, serverID: server.id) {
            options = found
        }
    }

    private func send() async {
        switch await model.send(draft) {
        case let .done(text):
            feedback.succeed(text)
            dismiss()
        case let .failed(text):
            feedback.fail(text)
        case .cancelled:
            break
        }
    }
}
