import Core
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Which parts of an event a row shows: the global list names the series or movie, a series
/// screen only the episode, a movie screen neither.
public enum HistoryRowScope: Sendable {
    case all, series, movie
}

extension HistoryEvent {
    var symbol: String {
        switch self {
        case .grabbed: "arrow.down.circle"
        case .imported: "tray.and.arrow.down"
        case .downloadFailed: "exclamationmark.circle"
        case .fileDeleted: "trash"
        case .fileMissing: "questionmark.folder"
        case .fileRenamed: "pencil"
        case .ignored: "nosign"
        case .importIncomplete: "exclamationmark.triangle"
        case .retagged: "tag"
        case .unknown: "questionmark.circle"
        }
    }

    /// Sonarr and Radarr draw every event in grey except a failed download, in red.
    var color: Color { isFailure ? .red : .secondary }
}

extension HistoryItem {
    /// "WEBDL-1080p · NZBgeek".
    var metaLine: String? {
        let parts = [quality, source].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "2 hours ago" for the last week, then the date.
    var shortDate: String {
        if Date.now.timeIntervalSince(date) < 7 * 86_400 {
            return date.formatted(.relative(presentation: .named))
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// One history event in a list.
public struct HistoryRow: View {
    let item: HistoryItem
    let scope: HistoryRowScope

    public init(item: HistoryItem, scope: HistoryRowScope) {
        self.item = item
        self.scope = scope
    }

    /// The bold first line: the series or movie in Activity, the episode on a series screen,
    /// and the event itself on a movie screen.
    private var headline: String {
        switch scope {
        case .all: item.mediaTitle
        case .series: item.episode ?? item.event.label
        case .movie: item.event.label
        }
    }

    /// The event under the headline, with the episode in Activity: "Grabbed · S01E05 · Home".
    private var eventLine: Text? {
        let event = Text(item.event.label).foregroundStyle(item.event.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        switch scope {
        case .all:
            guard let episode = item.episode else { return event }
            return Text("\(event)\(Text(" · \(episode)").foregroundStyle(.secondary))")
        case .series:
            return item.episode == nil ? nil : event
        case .movie:
            return nil
        }
    }

    public var body: some View {
        // Laid out like a queue row: the event icon in its own column, the headline beside it.
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.event.symbol)
                .font(.title3)
                .foregroundStyle(item.event.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(headline)
                        .font(.headline)
                        .foregroundStyle(scope == .movie && item.event.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(item.shortDate)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let eventLine {
                    eventLine
                        .font(.subheadline)
                        .lineLimit(1)
                }
                if !item.sourceTitle.isEmpty {
                    Text(item.sourceTitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let meta = item.metaLine {
                    Text(meta)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A row that opens the event's details on tap, with a long-press menu.
public struct HistoryRowButton: View {
    let item: HistoryItem
    let scope: HistoryRowScope
    let select: (HistoryItem) -> Void
    let markFailed: (HistoryItem) -> Void
    @Environment(\.markFailedHost) private var host

    public init(item: HistoryItem, scope: HistoryRowScope, select: @escaping (HistoryItem) -> Void, markFailed: @escaping (HistoryItem) -> Void) {
        self.item = item
        self.scope = scope
        self.select = select
        self.markFailed = markFailed
    }

    public var body: some View {
        Button { select(item) } label: {
            HistoryRow(item: item, scope: scope)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !item.sourceTitle.isEmpty {
                Button("Copy Release Name", systemImage: "doc.on.doc") { copyToPasteboard(item.sourceTitle) }
            }
            if item.event.canMarkFailed {
                Button("Mark as Failed", systemImage: "xmark.circle", role: .destructive) { markFailed(item) }
            }
        }
        .modifier(RowMarkFailed(item: item, host: host))
    }
}

/// Where a history list keeps its "Mark as failed?" question, so the row it is about can show it.
struct MarkFailedHost {
    let pending: Binding<HistoryItem?>
    let perform: (HistoryItem) async -> Void
}

extension EnvironmentValues {
    @Entry var markFailedHost: MarkFailedHost?
}

/// The question on the row it is about, so on iPhone it points at that row.
private struct RowMarkFailed: ViewModifier {
    let item: HistoryItem
    let host: MarkFailedHost?

    func body(content: Content) -> some View {
        if let host {
            content.modifier(MarkFailedDialog(
                pendingFailure: Binding(
                    get: { host.pending.wrappedValue?.id == item.id ? host.pending.wrappedValue : nil },
                    set: { if $0 == nil, host.pending.wrappedValue?.id == item.id { host.pending.wrappedValue = nil } }
                ),
                perform: host.perform
            ))
        } else {
            content
        }
    }
}

func copyToPasteboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #endif
}

/// Every field an event carries.
struct HistoryDetailSheet: View {
    let item: HistoryItem
    /// Marks the grab as failed and returns whether it worked.
    let markFailed: (HistoryItem) async -> Bool
    @State private var pendingFailure: HistoryItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // A plain icon and text: a Label here made the row very tall.
                    LabeledContent("Event") {
                        HStack(spacing: 6) {
                            Image(systemName: item.event.symbol)
                            Text(item.event.label)
                        }
                        .foregroundStyle(item.event.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                    LabeledContent("Date", value: item.date.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Title", value: item.mediaTitle)
                    if let episode = item.episode {
                        LabeledContent("Episode", value: episode)
                    }
                    if let quality = item.quality {
                        LabeledContent("Quality", value: quality)
                    }
                }
                if !item.sourceTitle.isEmpty {
                    Section("Release") {
                        Text(item.sourceTitle)
                            .textSelection(.enabled)
                    }
                }
                if !item.details.isEmpty {
                    Section("Details") {
                        ForEach(item.details, id: \.self) { detail in
                            DetailRow(detail: detail)
                        }
                    }
                }
                if item.event.canMarkFailed {
                    Section {
                        // No icon: in a form it took the app's blue tint next to the red text.
                        Button("Mark as Failed", role: .destructive) {
                            pendingFailure = item
                        }
                        // Hung on the button, so the question points at it rather than the top of the sheet.
                        .modifier(MarkFailedDialog(pendingFailure: $pendingFailure) { item in
                            if await markFailed(item) { dismiss() }
                        })
                    }
                }
            }
            .navigationTitle(item.event.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .feedbackBanner()
    }
}

/// Short values sit on the right; long ones (paths, links) go under their label.
private struct DetailRow: View {
    let detail: HistoryDetail

    var body: some View {
        if detail.value.count > 28 {
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.label)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(detail.value)
                    .textSelection(.enabled)
            }
        } else {
            LabeledContent(detail.label) {
                Text(detail.value)
                    .textSelection(.enabled)
            }
        }
    }
}

extension View {
    /// The details sheet and the mark-as-failed confirmation for a list of history rows.
    /// `markFailed` does the work; the banner and haptics are handled here.
    public func historyInteractions(
        selected: Binding<HistoryItem?>,
        pendingFailure: Binding<HistoryItem?>,
        markFailed: @escaping (HistoryItem) async throws(APIError) -> Void
    ) -> some View {
        modifier(HistoryInteractions(selected: selected, pendingFailure: pendingFailure, markFailed: markFailed))
    }
}

private struct HistoryInteractions: ViewModifier {
    @Binding var selected: HistoryItem?
    @Binding var pendingFailure: HistoryItem?
    let markFailed: (HistoryItem) async throws(APIError) -> Void
    @Environment(FeedbackCenter.self) private var feedback

    func body(content: Content) -> some View {
        content
            .sheet(item: $selected) { item in
                HistoryDetailSheet(item: item, markFailed: run)
            }
            // Each row asks its own question, so it points at that row (see HistoryRowButton).
            .environment(\.markFailedHost, MarkFailedHost(pending: $pendingFailure) { _ = await run($0) })
    }

    private func run(_ item: HistoryItem) async -> Bool {
        await feedback.run("Marking as failed", success: "Marked as failed") { () async throws(APIError) in
            try await markFailed(item)
        }
    }
}

/// "Mark as failed?", naming the release and what the server does next.
private struct MarkFailedDialog: ViewModifier {
    @Binding var pendingFailure: HistoryItem?
    let perform: (HistoryItem) async -> Void
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Mark as failed?",
            isPresented: Binding(get: { pendingFailure != nil }, set: { if !$0 { pendingFailure = nil } }),
            titleVisibility: .visible,
            presenting: pendingFailure
        ) { item in
            Button("Mark as Failed", role: .destructive) {
                Task { await perform(item) }
            }
        } message: { item in
            Text("\(item.sourceTitle)\n\nThe release is blocklisted so it won't be grabbed again. \(serviceName(item)) then searches for another if Redownload Failed is on.")
        }
    }

    private func serviceName(_ item: HistoryItem) -> String {
        environment.registry.module(for: item.kindID)?.kind.displayName ?? "The server"
    }
}
