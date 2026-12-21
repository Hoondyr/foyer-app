import Core
import SwiftUI
import UIKit

/// Quick Links as speed-dial tiles: the site's icon, its name under it, and an Add tile.
struct QuickLinksGrid: View {
    @Binding var list: QuickLinkList
    let onAdd: () -> Void
    let onEdit: (QuickLink) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var refreshes: [UUID: Int] = [:]
    @State private var pendingDelete: QuickLink?

    private var columns: [GridItem] {
        sizeClass == .regular
            ? [GridItem(.adaptive(minimum: 84), spacing: 12)]
            : Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick Links").font(.headline)
            LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
                ForEach(list.links) { link in
                    Button { openURL(link.url) } label: { tile(for: link) }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: link) }
                        // Hung on the tile, so the question points at the link it deletes.
                        .confirmation("Delete \(link.displayName)?", for: link, pending: $pendingDelete) { link in
                            Button("Delete", role: .destructive) {
                                SiteIconCache.remove(link.id)
                                withAnimation { list.remove(id: link.id) }
                            }
                        }
                        .draggable(link.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                            withAnimation { list.move(id: id, before: link.id) }
                            return true
                        }
                }
                Button(action: onAdd) { addTile }
                    .buttonStyle(.plain)
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                        withAnimation { list.move(id: id, before: nil) }
                        return true
                    }
            }
            if list.links.isEmpty {
                Text("Add sites you open often, like your indexers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func tile(for link: QuickLink) -> some View {
        VStack(spacing: 6) {
            SiteIconView(link: link, refresh: refreshes[link.id] ?? 0) { title in
                var named = link
                named.name = title
                list.update(named)
            }
            Text(link.displayName)
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: 76)
        }
        .contentShape(.rect)
    }

    private var addTile: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .frame(width: 60, height: 60)
                .overlay { Image(systemName: "plus").font(.title2).foregroundStyle(.tint) }
            Text("Add").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }

    @ViewBuilder private func menu(for link: QuickLink) -> some View {
        Button("Edit", systemImage: "pencil") { onEdit(link) }
        Button("Copy Link", systemImage: "doc.on.doc") { UIPasteboard.general.url = link.url }
        Button("Refresh Icon", systemImage: "arrow.clockwise") {
            SiteIconCache.remove(link.id)
            refreshes[link.id, default: 0] += 1
        }
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = link }
    }
}
