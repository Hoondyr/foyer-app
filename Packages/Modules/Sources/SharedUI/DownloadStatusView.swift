import Core
import SwiftUI

extension DownloadState {
    /// Shows a bar while bytes are moving or waiting partway.
    public var showsProgress: Bool {
        switch status {
        case .downloading, .paused: true
        case .queued: progress > 0
        default: false
        }
    }

    /// "Downloading 34% · 52s left", "Paused 34%", "Queued", in Activity's words and colours.
    public var statusText: Text {
        var details = ""
        if status == .downloading || status == .paused {
            details += " \(progress.formatted(.percent.precision(.fractionLength(0))))"
        }
        if let timeLeft, status == .downloading {
            details += " · \(timeLeft.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))) left"
        }
        return Text(status.label + details).foregroundStyle(status.color)
    }
}

/// The thin bar under a detail row while an item downloads, tinted like Activity's.
public struct DownloadProgressBar: View {
    let state: DownloadState

    public init(state: DownloadState) {
        self.state = state
    }

    public var body: some View {
        ProgressView(value: state.progress)
            .tint(state.status.color)
            .animation(.default, value: state.progress)
            .accessibilityLabel(state.status.label)
    }
}

/// The status line and bar together, for screens that show one item's download (a movie, an album).
public struct DownloadStatusView: View {
    let state: DownloadState

    public init(state: DownloadState) {
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            state.statusText
                .monospacedDigit()
            if state.showsProgress {
                DownloadProgressBar(state: state)
            }
        }
    }
}

extension View {
    /// Asks for the item's queue now and every 5 seconds while the screen is open, like Activity.
    public func pollingDownloads(_ refresh: @escaping @MainActor () async -> Void) -> some View {
        task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
