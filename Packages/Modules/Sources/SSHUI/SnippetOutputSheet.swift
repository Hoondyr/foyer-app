import Core
import SSHCore
import SharedUI
import SwiftUI

/// Runs a snippet and shows its output live. A status row on top says how it's
/// going, with Run Again and Copy; closing the sheet stops reading and drops the connection.
struct SnippetOutputSheet: View {
    enum Status: Equatable {
        case running, finished(Int), failed(String)
    }

    let snippet: Snippet
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var lines: [String] = []
    @State private var trimmed = false
    @State private var status = Status.running
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if trimmed {
                            Text("Showing the last 256 KB.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if text.isEmpty {
                            if status != .running {
                                Text("No output.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            // One Text per line, laid out lazily: one Text of 256 KB stutters.
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(lines.indices, id: \.self) { index in
                                    Text(lines[index].isEmpty ? " " : lines[index])
                                        .font(.footnote.monospaced())
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding()
                }
                .onChange(of: lines.count) { reader.scrollTo("end", anchor: .bottom) }
            }
            .safeAreaInset(edge: .top, spacing: 0) { statusRow }
            .navigationTitle(snippet.name)
            .navigationSubtitle(instance.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: attempt) { await run() }
        }
        .feedbackBanner()
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            switch status {
            case .running:
                ProgressView()
                Text("Running")
                    .foregroundStyle(.secondary)
            case .finished(0):
                Label("Finished", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case let .finished(code):
                Label("Exited with code \(code)", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            Spacer()
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = text
                feedback.succeed("Copied")
            }
            .disabled(text.isEmpty)
            Button("Run Again", systemImage: "arrow.clockwise") { attempt += 1 }
                .disabled(status == .running)
        }
        .font(.subheadline)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func run() async {
        status = .running
        show(SnippetOutput())
        let output = OutputBox()
        let client = SSHCommandClient(instance: instance, address: environment.sshAddress(for: instance))
        // Redraws at most ten times a second while output is new; cleaning the text isn't free,
        // and the last lines of a burst still show when nothing follows them.
        let redraw = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                if output.dirty {
                    output.dirty = false
                    show(output.value)
                }
            }
        }
        do {
            for try await chunk in client.output(snippet.command) {
                switch chunk {
                case let .bytes(bytes):
                    output.value.append(bytes)
                    output.dirty = true
                case let .exit(code):
                    status = .finished(code)
                }
            }
        } catch {
            if !Task.isCancelled {
                status = .failed(SSHCommandClient.message(for: error, instance: instance))
            }
        }
        redraw.cancel()
        show(output.value)
        await client.close()
    }

    private func show(_ output: SnippetOutput) {
        text = output.text
        lines = text.hasSuffix("\n") ? text.dropLast().components(separatedBy: "\n") : text.components(separatedBy: "\n")
        trimmed = output.trimmed
    }
}

/// The output of one run, shared between the reading loop and the redraw loop.
@MainActor private final class OutputBox {
    var value = SnippetOutput()
    var dirty = false
}
