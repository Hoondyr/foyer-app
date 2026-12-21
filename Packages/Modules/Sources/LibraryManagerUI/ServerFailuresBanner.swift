import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

extension FeedbackCenter {
    /// Shows what a mass change did: "Updated 12 series", or which server failed and why.
    public func report(_ outcome: BulkOutcome, verb: String, singular: String, plural: String) {
        let failures = outcome.failures.filter { $0.error != .cancelled }
        if outcome.failures.isEmpty {
            succeed(outcome.message(verb: verb, singular: singular, plural: plural))
        } else if !failures.isEmpty {
            fail(BulkOutcome(succeeded: outcome.succeeded, failures: failures).message(verb: verb, singular: singular, plural: plural))
        }
    }
}

/// The server an item is on, under its title when several servers are ticked.
public struct ServerNameLabel: View {
    let name: String

    public init(name: String) {
        self.name = name
    }

    public var body: some View {
        Label(name, systemImage: "server.rack")
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
    }
}

/// Mass edits that only make sense on one server (profiles, folders and tags differ between
/// servers). With picks on several servers they're disabled and the section says why.
public struct BulkServerSection<Content: View>: View {
    let isOneServer: Bool
    let content: Content

    public init(isOneServer: Bool, @ViewBuilder content: () -> Content) {
        self.isOneServer = isOneServer
        self.content = content()
    }

    public var body: some View {
        if isOneServer {
            content
        } else {
            Section("Pick items from one server to change profile, folder or tags") {
                content.disabled(true)
            }
        }
    }
}
