import AppIntents
import Foundation
import SSHUI

/// A saved snippet in Shortcuts.
struct SnippetEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Snippet")
    static let defaultQuery = SnippetEntityQuery()

    let id: UUID
    let name: String
    let detail: String

    init(_ choice: SnippetShortcutChoice) {
        id = choice.id
        name = choice.name
        detail = choice.detail
    }

    var displayRepresentation: DisplayRepresentation {
        detail.isEmpty
            ? DisplayRepresentation(title: "\(name)")
            : DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

/// Every saved snippet, for Open Snippet in Foyer and for resolving a saved shortcut's pick.
struct SnippetEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [SnippetEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SnippetEntity] {
        await MainActor.run { SnippetShortcutRunner.snippets(outputOnly: false) }.map(SnippetEntity.init)
    }

    func entities(matching string: String) async throws -> [SnippetEntity] {
        try await suggestedEntities().filter {
            $0.name.localizedCaseInsensitiveContains(string) || $0.detail.localizedCaseInsensitiveContains(string)
        }
    }
}

/// Run Snippet's picker: Show Output snippets only, since Terminal ones need the app.
struct OutputSnippetOptions: DynamicOptionsProvider {
    func results() async throws -> [SnippetEntity] {
        await MainActor.run { SnippetShortcutRunner.snippets(outputOnly: true) }.map(SnippetEntity.init)
    }
}

/// An SSH host in Shortcuts.
struct SSHHostEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "SSH Host")
    static let defaultQuery = SSHHostQuery()

    let id: UUID
    let name: String
    let detail: String

    init(_ host: SnippetShortcutHost) {
        id = host.id
        name = host.name
        detail = host.detail
    }

    var displayRepresentation: DisplayRepresentation {
        detail.isEmpty
            ? DisplayRepresentation(title: "\(name)")
            : DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

struct SSHHostQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [SSHHostEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SSHHostEntity] {
        await MainActor.run { SnippetShortcutRunner.hosts() }.map(SSHHostEntity.init)
    }
}
