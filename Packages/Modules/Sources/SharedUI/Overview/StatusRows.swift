import Core
import SwiftUI

/// The status board: one card per kind, a row per server with whether it answered and how fast.
struct StatusBoard: View {
    let rows: [ServerStatusRow]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Status").font(.headline)
            ForEach(groups, id: \.kind.id) { group in
                VStack(spacing: 0) {
                    ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading, 52) }
                        Button { open(row, path: row.update == nil ? nil : "system/updates") } label: {
                            StatusRow(row: row, kind: group.kind)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Open Web UI", systemImage: "safari") { open(row, path: nil) }
                            if row.update != nil {
                                Button("Open Updates", systemImage: "arrow.down.circle") { open(row, path: "system/updates") }
                            }
                        }
                    }
                }
                .foyerCard()
            }
        }
    }

    private var groups: [(kind: ServiceKind, rows: [ServerStatusRow])] {
        environment.registry.kinds.compactMap { kind in
            let matching = rows.filter { $0.kindID == kind.id }
            return matching.isEmpty ? nil : (kind, matching)
        }
    }

    private func open(_ row: ServerStatusRow, path: String?) {
        guard let instance = environment.instances.instances.first(where: { $0.id == row.server.id }) else { return }
        let base = environment.activeRoutes[instance.id] ?? instance.baseURL
        openURL(path.map { WebLink(title: "Web UI", path: $0, systemImage: "safari").url(base: base) } ?? base)
    }
}

private struct StatusRow: View {
    let row: ServerStatusRow
    let kind: ServiceKind

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind.systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    StatusDot(isUp ? Color.green : Color.red)
                    Text(row.server.name).lineLimit(1)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let update = row.update {
                Text("Update \(update)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private var isUp: Bool {
        if case .up = row.state { return true }
        return false
    }

    private var detail: String {
        var parts: [String] = []
        switch row.state {
        case let .up(milliseconds): parts.append("\(milliseconds) ms")
        case let .down(reason): parts.append(reason)
        }
        if let version = row.version { parts.append("v\(version)") }
        if row.usingFallback { parts.append("Fallback") }
        return parts.joined(separator: " · ")
    }
}
