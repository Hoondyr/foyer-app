import Core
import PortainerCore
import SharedUI
import SwiftUI

/// A container's log: how many lines, follow, timestamps, search and share.
struct LogsScreen: View {
    let name: String
    @State private var model: LogsModel

    init(env: Int, id: String, name: String, client: any PortainerServicing) {
        self.name = name
        _model = State(initialValue: LogsModel(env: env, id: id, client: client))
    }

    private static let tails: [(title: String, tail: LogTail)] = [
        ("Last 100 Lines", .last(100)), ("Last 500 Lines", .last(500)), ("Last 1,000 Lines", .last(1000)), ("Everything", .all),
    ]

    var body: some View {
        LoadableView(model.state, isEmpty: { _ in model.lines.isEmpty }, emptyTitle: "No Log Lines", emptySystemImage: "text.alignleft") {
            await model.load()
        } content: { _ in
            ScrollViewReader { proxy in
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.visibleLines.enumerated()), id: \.offset) { index, line in
                            LogLineView(line: line, showTime: model.showTimestamps)
                                .id(index)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .textSelection(.enabled)
                }
                .onChange(of: model.visibleLines.count) {
                    if model.follow, let last = model.visibleLines.indices.last { proxy.scrollTo(last, anchor: .bottom) }
                }
                .onAppear {
                    if let last = model.visibleLines.indices.last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the log")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ShareLink(item: model.shareText, subject: Text("\(name) log")) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Menu("Options", systemImage: "line.3.horizontal.decrease.circle") {
                    Picker("Lines", selection: Binding(get: { model.tail }, set: { tail in
                        model.tail = tail
                        Task { await model.load() }
                    })) {
                        ForEach(Self.tails, id: \.title) { option in Text(option.title).tag(option.tail) }
                    }
                    Toggle("Follow", systemImage: "arrow.down.to.line", isOn: $model.follow)
                    Toggle("Timestamps", systemImage: "clock", isOn: $model.showTimestamps)
                }
            }
        }
        .task { await model.load() }
        .task(id: model.follow) {
            // New lines every two seconds while Follow is on; stops when the screen closes.
            guard model.follow else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await model.poll()
            }
        }
        .refreshable { await model.load() }
    }
}

private struct LogLineView: View {
    let line: LogLine
    let showTime: Bool

    var body: some View {
        (timeText + Text(line.text))
            .font(.caption.monospaced())
            // Many apps log everything to stderr, so it isn't coloured as an error.
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timeText: Text {
        guard showTime, let time = line.time else { return Text("") }
        // "2026-12-13T10:00:05.123456789Z" → "2026-12-13 10:00:05 "
        let short = time.replacingOccurrences(of: "T", with: " ").split(separator: ".").first.map(String.init) ?? time
        return Text(short + " ").foregroundStyle(.secondary)
    }
}
