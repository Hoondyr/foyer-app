import Core
import SharedUI
import SwiftUI
import TracearrCore

enum TracearrFormat {
    /// "2h 28m", "21m", "45s".
    static func duration(milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1000)
        if seconds < 60 { return "\(seconds)s" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    /// Watch time in hours as "6h 30m".
    static func hours(_ hours: Double) -> String {
        duration(milliseconds: Int((hours * 3_600_000).rounded()))
    }

    /// kbps as "24.5 Mbps" or "800 kbps".
    static func bitrate(_ kbps: Int) -> String {
        kbps >= 1000 ? "\((Double(kbps) / 1000).formatted(.number.precision(.fractionLength(0...1)))) Mbps" : "\(kbps) kbps"
    }

    /// "HEVC → H.264", or just "HEVC" when nothing changed.
    static func change(_ source: String?, _ stream: String?) -> String? {
        switch (source, stream) {
        case let (source?, stream?) where source != stream: "\(source) → \(stream)"
        case let (source?, _): source
        case let (nil, stream): stream
        }
    }

    /// "VideoCodecNotSupported" → "Video codec not supported".
    static func reason(_ raw: String) -> String {
        var words: [String] = []
        var current = ""
        for character in raw {
            if character.isUppercase, !current.isEmpty, !(current.last?.isUppercase ?? false) {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        let sentence = words.map { $0.count > 1 && $0.allSatisfy(\.isUppercase) ? $0 : $0.lowercased() }.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}

extension TracearrDecision {
    var color: Color {
        switch self {
        case .directPlay: .green
        case .directStream: .secondary
        case .transcode: .orange
        }
    }
}

/// A stream or play as a list row: poster, title, the episode or album line, the user and
/// how it plays, then a progress bar with the time left.
struct StreamRowView: View {
    let row: TracearrStreamRow
    /// Adds the media server's name when Tracearr watches more than one.
    let showsServer: Bool

    private var stream: TracearrStream { row.stream }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(source: row.posterURL.map { ImageSource(url: $0) }, width: 44, aspectRatio: stream.mediaType == "track" ? 1 : 2.0 / 3.0)
            VStack(alignment: .leading, spacing: 2) {
                Text(stream.title).font(.body).lineLimit(1)
                if !stream.subtitle.isEmpty {
                    Text(stream.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(personLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let progress = stream.progress {
                    HStack(spacing: 8) {
                        ProgressView(value: progress)
                            .tint(stream.isPaused ? Color.secondary : Color.accentColor)
                        Text(timeLeft)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.top, 4)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var personLine: String {
        var parts = [stream.username]
        if stream.isPaused { parts.append("Paused") }
        parts.append(stream.decision.title)
        if showsServer, !stream.serverName.isEmpty { parts.append(stream.serverName) }
        return parts.joined(separator: " · ")
    }

    private var timeLeft: String {
        guard let duration = stream.durationMS else { return "" }
        let left = max(0, duration - stream.progressMS)
        return left < 60_000 ? "Ending" : "\(TracearrFormat.duration(milliseconds: left)) left"
    }
}

/// One stream (or history play): what's playing, on what, and how. A live stream can be
/// stopped from here.
struct StreamScreen: View {
    let row: TracearrStreamRow
    let instances: [ServiceInstance]
    /// A stream playing now (with Stop Stream), not a play from History.
    let live: Bool
    var play: TracearrPlay?
    /// The user row opens their screen (not when already coming from it).
    var opensPerson = true

    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var stopping = false

    private var stream: TracearrStream { row.stream }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    PosterView(source: row.posterURL.map { ImageSource(url: $0) }, width: 80, aspectRatio: stream.mediaType == "track" ? 1 : 2.0 / 3.0)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stream.title).font(.headline)
                        if !stream.subtitle.isEmpty {
                            Text(stream.subtitle).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(stream.username).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if opensPerson, let server {
                    NavigationLink {
                        PersonScreen(server: server, instances: instances, userID: play?.userID, username: stream.username)
                    } label: {
                        Label(stream.username, systemImage: "person.crop.circle")
                    }
                }
            }
            Section("Playback") {
                if live {
                    LabeledContent("State", value: stream.isPaused ? "Paused" : "Playing")
                    if let duration = stream.durationMS {
                        LabeledContent("Progress", value: "\(TracearrFormat.duration(milliseconds: stream.progressMS)) of \(TracearrFormat.duration(milliseconds: duration))")
                    }
                } else if let play {
                    LabeledContent("Watched", value: watchedText(play))
                    if play.watched { LabeledContent("Finished", value: "Yes") }
                }
                LabeledContent("Started", value: stream.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let stopped = play?.stoppedAt {
                    LabeledContent("Stopped", value: stopped.formatted(date: .abbreviated, time: .shortened))
                }
                if let profile = stream.profileName { LabeledContent("Profile", value: profile) }
                if !stream.serverName.isEmpty { LabeledContent("Media Server", value: stream.serverName) }
            }
            if !deviceRows.isEmpty {
                Section("Device") {
                    ForEach(deviceRows, id: \.0) { LabeledContent($0.0, value: $0.1) }
                }
            }
            Section("Quality") {
                LabeledContent("Playback", value: stream.decision.title)
                if let resolution = stream.resolution { LabeledContent("Resolution", value: resolution) }
                if let video = TracearrFormat.change(stream.sourceVideoCodec, stream.streamVideoCodec) {
                    LabeledContent("Video", value: video)
                }
                if let audio = TracearrFormat.change(stream.sourceAudioCodec, stream.streamAudioCodec) {
                    LabeledContent("Audio", value: [audio, stream.audioChannels].compactMap(\.self).joined(separator: " "))
                }
                if let bitrate = stream.bitrate { LabeledContent("Bitrate", value: TracearrFormat.bitrate(bitrate)) }
                if let subtitle = stream.subtitleTrack { LabeledContent("Subtitles", value: subtitle) }
                if !stream.transcodeReasons.isEmpty {
                    LabeledContent("Transcode Reasons") {
                        Text(stream.transcodeReasons.map(TracearrFormat.reason).joined(separator: "\n"))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            if live, client != nil {
                Section {
                    Button("Stop Stream", systemImage: "stop.fill", role: .destructive) { stopping = true }
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(stream.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $stopping) {
            StopStreamSheet(title: stream.title) { message in
                guard let client else { return .failed(.notFound) }
                do throws(APIError) {
                    try await client.stopStream(id: stream.id, message: message)
                    // Home's Now Playing drops it now rather than at its next poll.
                    await TracearrHomeStore.shared.nowPlaying?.load()
                    return .stopped
                } catch {
                    return TracearrStopError.alreadyEnded(error) ? .alreadyEnded : .failed(error)
                }
            } onDone: { dismiss() }
        }
    }

    private var server: TracearrServer? {
        environment.tracearrServers(instances.filter { $0.id == row.server.id }).first
    }

    private var client: (any TracearrServicing)? { server?.client }

    private var deviceRows: [(String, String)] {
        [("Player", stream.player), ("Product", stream.product == stream.player ? nil : stream.product), ("Platform", stream.platform), ("Device", stream.device)]
            .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
    }

    private func watchedText(_ play: TracearrPlay) -> String {
        let time = TracearrFormat.duration(milliseconds: play.watchedMS)
        guard let percent = play.percentComplete else { return time }
        return "\(time) (\((percent / 100).formatted(.percent.precision(.fractionLength(0)))))"
    }
}

/// Asks before stopping a stream, with an optional message the viewer sees.
struct StopStreamSheet: View {
    let title: String
    let stop: @MainActor (String?) async -> TracearrStopResult
    var onDone: @MainActor () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(FeedbackCenter.self) private var feedback
    @State private var message = ""
    @State private var sending = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Message", text: $message, prompt: Text("Optional"), axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text("Shown to the viewer when their stream stops.")
                }
            }
            .navigationTitle("Stop \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Stop", role: .destructive) {
                        guard !sending else { return }
                        sending = true
                        Task {
                            let result = await stop(message)
                            sending = false
                            switch result {
                            case .stopped:
                                feedback.succeed("Stopped \(title)")
                                dismiss()
                                onDone()
                            case .alreadyEnded:
                                feedback.succeed("\(title) had already ended")
                                dismiss()
                                onDone()
                            case let .failed(error):
                                feedback.fail(error)
                            }
                        }
                    }
                    .tint(.red)
                    .disabled(sending)
                }
            }
            .feedbackBanner()
        }
        .presentationDetents([.medium])
    }
}
