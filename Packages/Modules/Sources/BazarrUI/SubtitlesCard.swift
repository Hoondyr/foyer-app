import BazarrCore
import Core
import SharedUI
import SwiftUI

/// The Subtitles card: one row per subtitle Bazarr has, one per wanted language that's
/// missing, Search and Manual Search in the header, and the language profile. Used below
/// Files on a movie, and in an episode's Subtitles sheet.
struct SubtitlesCard: View {
    @State private var model: SubtitleCardModel
    /// Shown under the profile picker on an episode, where the profile belongs to the series.
    let profileNote: String?
    /// Told after a change, so the series' episode tags can refresh.
    var onChange: () -> Void = {}

    @Environment(FeedbackCenter.self) private var feedback
    @State private var manualSearch = false
    @State private var pendingDelete: BazarrSubtitle?

    init(item: BazarrItem, client: any BazarrServicing, profileNote: String? = nil, onChange: @escaping () -> Void = {}) {
        _model = State(initialValue: SubtitleCardModel(item: item, client: client))
        self.profileNote = profileNote
        self.onChange = onChange
    }

    var body: some View {
        Section {
            rows
        } header: {
            header
        } footer: {
            if let profileNote, model.content.value?.state != nil {
                Text(profileNote)
            }
        }
    }

    /// The header carries the card's load and its sheet: modifiers on a Section in a List
    /// would apply to each row.
    private var header: some View {
        HStack {
            Text("Subtitles")
            Spacer()
            if let state = model.content.value?.state {
                HStack(spacing: 14) {
                    if !state.missing.isEmpty {
                        Button("Search", systemImage: "magnifyingglass") { searchMissing(state) }
                    }
                    Button("Manual Search", systemImage: "list.bullet.rectangle") { manualSearch = true }
                }
                .labelStyle(.iconOnly)
                .font(.footnote)
                .textCase(nil)
            }
        }
        .task {
            if case .idle = model.content { await model.load() }
        }
        .sheet(isPresented: $manualSearch) {
            ManualSubtitleSearchSheet(model: model) { onChange() }
        }
    }

    @ViewBuilder private var rows: some View {
        switch model.content {
        case .idle, .loading(.none):
            HStack { Spacer(); ProgressView(); Spacer() }
        case let .failed(error, .none):
            failureRow(error)
        case let .loading(.some(content)), let .loaded(content), let .failed(_, .some(content)):
            if case let .failed(error, _) = model.content { failureRow(error) }
            switch content {
            case .notInBazarr:
                Text("Not in Bazarr yet.").foregroundStyle(.secondary)
            case let .ready(state):
                if state.subtitles.isEmpty && state.missing.isEmpty {
                    Text("No subtitles wanted.").foregroundStyle(.secondary)
                }
                ForEach(state.subtitles) { subtitle in
                    subtitleRow(subtitle)
                }
                ForEach(state.missing) { language in
                    missingRow(language)
                }
                profilePicker(state)
            }
        }
    }

    private func failureRow(_ error: APIError) -> some View {
        HStack {
            Label(error.userMessage, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.callout)
            Spacer()
            Button("Try Again") { Task { await model.load() } }
                .buttonStyle(.borderless)
        }
    }

    private func subtitleRow(_ subtitle: BazarrSubtitle) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(subtitle.name)
                LanguageBadges(forced: subtitle.forced, hi: subtitle.hi)
            }
            Text(subtitle.isEmbedded ? "Embedded" : "External")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            if !subtitle.isEmbedded {
                Button("Sync", systemImage: "waveform") { sync(subtitle) }
                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = subtitle }
            }
        }
        .confirmationDialog(
            "Delete \(subtitle.name) subtitles?",
            isPresented: Binding(get: { pendingDelete == subtitle }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { delete(subtitle) }
        }
    }

    private func missingRow(_ language: BazarrLanguage) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            Text(language.name)
            LanguageBadges(forced: language.forced, hi: language.hi)
            Spacer()
            Button("Search \(language.name)", systemImage: "magnifyingglass") { search(language) }
                .rowIconButton()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(language.name) missing")
    }

    private func profilePicker(_ state: BazarrSubtitleState) -> some View {
        Picker("Language Profile", selection: Binding(get: { state.profileID }, set: { setProfile($0) })) {
            Text("None").tag(Int?.none)
            ForEach(model.profiles) { profile in
                Text(profile.name).tag(Int?.some(profile.id))
            }
            // A profile Bazarr has but the list didn't load: still show its id rather than nothing.
            if let id = state.profileID, !model.profiles.contains(where: { $0.id == id }) {
                Text("Profile \(id)").tag(Int?.some(id))
            }
        }
    }

    // MARK: Actions

    private func search(_ language: BazarrLanguage) {
        Task {
            await feedback.subtitleSearch(
                "Searching for \(language.name) subtitles…",
                notFound: "No \(language.name) subtitles found",
                success: "Downloaded \(language.name) subtitles"
            ) { () async throws(APIError) -> SearchOutcome in try await model.search(language) }
            onChange()
        }
    }

    private func searchMissing(_ state: BazarrSubtitleState) {
        Task {
            await feedback.subtitleSearch(
                "Searching for missing subtitles…",
                notFound: "No subtitles found",
                success: "Downloaded missing subtitles"
            ) { () async throws(APIError) -> SearchOutcome in try await model.searchMissing() }
            onChange()
        }
    }

    private func sync(_ subtitle: BazarrSubtitle) {
        Task {
            await feedback.run("Asking Bazarr to sync…", success: "Bazarr is syncing \(subtitle.name) subtitles") { () async throws(APIError) in
                try await model.sync(subtitle)
            }
        }
    }

    private func delete(_ subtitle: BazarrSubtitle) {
        Task {
            await feedback.run("Deleting \(subtitle.name) subtitles…", success: "Deleted \(subtitle.name) subtitles") { () async throws(APIError) in
                try await model.delete(subtitle)
            }
            onChange()
        }
    }

    private func setProfile(_ id: Int?) {
        let name = id.flatMap { id in model.profiles.first { $0.id == id }?.name } ?? "None"
        Task {
            await feedback.run("Changing language profile…", success: "Language profile: \(name)") { () async throws(APIError) in
                try await model.setProfile(id)
            }
            onChange()
        }
    }
}

/// "Forced" and "HI" capsules next to a language.
struct LanguageBadges: View {
    let forced: Bool
    let hi: Bool

    var body: some View {
        HStack(spacing: 4) {
            if forced { badge("Forced") }
            if hi { badge("HI") }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}
