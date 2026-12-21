import BazarrCore
import Core
import SharedUI
import SwiftUI

/// Bazarr's provider results for one movie or episode, best score first. Tapping one
/// downloads it, closes the sheet and reloads the card.
struct ManualSubtitleSearchSheet: View {
    let model: SubtitleCardModel
    let onDownloaded: () -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var results: Loadable<[BazarrProviderResult]> = .idle
    @State private var downloading: BazarrProviderResult.ID?

    var body: some View {
        NavigationStack {
            LoadableView(results, isEmpty: \.isEmpty, emptyTitle: "No Subtitles Found", emptySystemImage: "captions.bubble", retry: { await load() }) { list in
                List(list.sorted { $0.score > $1.score }) { result in
                    Button { download(result) } label: { row(result) }
                        .disabled(downloading != nil)
                }
            }
            .navigationTitle("Manual Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
            }
            .feedbackBanner()
        }
        .task {
            guard case .idle = results else { return }
            await load()
        }
    }

    private func row(_ result: BazarrProviderResult) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(result.provider).font(.headline)
                Text(result.language.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LanguageBadges(forced: result.forced, hi: result.hi)
                Spacer()
                if downloading == result.id {
                    ProgressView()
                } else {
                    Text("\(result.score)%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            ForEach(result.releaseInfo, id: \.self) { release in
                Text(release).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let uploader = result.uploader, !uploader.isEmpty {
                Text(uploader).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }

    private func load() async {
        let previous = results.value
        results = .loading(previous: previous)
        do throws(APIError) {
            results = .loaded(try await model.providers())
        } catch .cancelled {
            results = .restoring(previous)
        } catch {
            results = .failed(error, previous: previous)
        }
    }

    private func download(_ result: BazarrProviderResult) {
        downloading = result.id
        Task {
            let ok = await feedback.run("Downloading from \(result.provider)…", success: "Downloaded subtitles from \(result.provider)") { () async throws(APIError) in
                try await model.download(result)
            }
            downloading = nil
            if ok {
                onDownloaded()
                dismiss()
            }
        }
    }
}
