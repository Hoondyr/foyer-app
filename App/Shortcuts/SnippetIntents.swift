import AppIntents
import Foundation
import SSHCore
import SSHUI

/// A failure Shortcuts shows as the action's error.
struct SnippetIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// Runs a Show Output snippet in the background and returns its output. Long runs keep going
/// past the usual 30 seconds, shown by iOS as a Live Activity (`LongRunningIntent`).
struct RunSnippetIntent: LongRunningIntent {
    static let title: LocalizedStringResource = "Run Snippet"
    static let description = IntentDescription("Runs a saved snippet on an SSH host and returns its output.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Snippet", optionsProvider: OutputSnippetOptions())
    var snippet: SnippetEntity

    @Parameter(title: "Host", description: "Only used for snippets saved for every SSH host.")
    var host: SSHHostEntity?

    @Parameter(title: "Continue If It Fails", description: "Returns the output even when the command exits with an error.", default: false)
    var continueOnFailure: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$snippet) on \(\.$host)") {
            \.$continueOnFailure
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let snippetID = snippet.id
        let hostID = host?.id
        let keepGoing = continueOnFailure
        // Progress is thread-safe; the run's heartbeat updates it from its own task.
        nonisolated(unsafe) let progress = progress
        let limit = Int64(SnippetShortcuts.timeLimit.components.seconds)
        let output: String
        do {
            // Before the Live Activity starts: a missing host is asked for straight away.
            try await MainActor.run { try SnippetShortcutRunner.check(snippet: snippetID, host: hostID) }
            // The bar counts time used of the 10-minute cap, ticking every second, so iOS sees
            // progress even while the command prints nothing.
            progress.totalUnitCount = limit
            progress.completedUnitCount = 0
            progress.localizedDescription = snippet.name
            output = try await performBackgroundTask {
                try await SnippetShortcutRunner.run(snippet: snippetID, host: hostID, continueOnFailure: keepGoing) { line, seconds in
                    progress.localizedAdditionalDescription = line
                    progress.completedUnitCount = min(Int64(seconds), limit - 1)
                }
            }
        } catch SnippetShortcutFailure.needsHost {
            throw $host.needsValueError("Which host?")
        } catch let failure as SnippetShortcutFailure {
            throw SnippetIntentError(message: failure.message)
        }
        progress.completedUnitCount = limit
        return .result(value: output)
    }
}

/// Opens Foyer on a new terminal that types the snippet's command (for Terminal snippets,
/// which ask for a password or other input).
struct OpenSnippetIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Snippet in Foyer"
    static let description = IntentDescription("Opens a terminal in Foyer that runs a saved snippet.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Snippet")
    var snippet: SnippetEntity

    @Parameter(title: "Host", description: "Only used for snippets saved for every SSH host.")
    var host: SSHHostEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$snippet) on \(\.$host)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        do {
            try SnippetShortcutRunner.openInTerminal(snippet: snippet.id, host: host?.id)
        } catch SnippetShortcutFailure.needsHost {
            throw $host.needsValueError("Which host?")
        } catch let failure as SnippetShortcutFailure {
            throw SnippetIntentError(message: failure.message)
        }
        return .result()
    }
}

/// Siri and Spotlight phrases, without making a shortcut first.
struct FoyerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunSnippetIntent(),
            phrases: [
                "Run snippet in \(.applicationName)",
                "Run \(\.$snippet) in \(.applicationName)",
            ],
            shortTitle: "Run Snippet",
            systemImageName: "chevron.left.forwardslash.chevron.right"
        )
    }
}
