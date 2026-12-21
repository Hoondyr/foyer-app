import Core
import SeerrCore
import SharedUI
import SwiftUI
import UIKit

/// One request: poster, title, what and who, its status, and Decline and Approve while it
/// waits. Tapping opens its title; the long-press menu has every action.
struct RequestRowView: View {
    let row: SeerrRequestRow
    let model: SeerrRequestsModel
    var showsServer = false
    /// Shows the status as text (the Requests screen; the card shows only pending ones).
    var showsStatus = false
    let open: (SeerrTitleID) -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @State private var deleting: SeerrRequestRow?

    private var isPending: Bool { row.request.status == .pending }
    private var isBusy: Bool { model.busy.contains(row.id) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if let id = row.titleID { open(id) }
            } label: {
                HStack(spacing: 12) {
                    PosterView(source: row.poster, width: 44)
                        .clipShape(.rect(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(row.name).lineLimit(1)
                            if row.request.is4k {
                                FourKChip()
                            }
                        }
                        Text(row.detailLine).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        if showsServer {
                            Text(row.server.name).font(.footnote).foregroundStyle(.secondary)
                        }
                        if showsStatus {
                            Text(row.statusLabel).font(.footnote).foregroundStyle(row.statusColor)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isPending {
                Button("Decline", systemImage: "xmark.circle") { Task { await decline() } }
                    .rowIconButton()
                    .tint(.red)
                    .disabled(isBusy)
                    .frame(minWidth: 44, minHeight: 44)
                Button("Approve", systemImage: "checkmark.circle") { Task { await approve() } }
                    .rowIconButton()
                    .disabled(isBusy)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .contextMenu { menu }
        .confirmation("Delete request for \(row.name)?", for: row, pending: $deleting) { row in
            Button("Delete Request", role: .destructive) { Task { await delete(row) } }
        }
    }

    @ViewBuilder private var menu: some View {
        if isPending {
            Button("Approve", systemImage: "checkmark.circle") { Task { await approve() } }
            Button("Decline", systemImage: "xmark.circle") { Task { await decline() } }
        }
        if row.request.status == .failed {
            Button("Try Again", systemImage: "arrow.clockwise") { Task { await retry() } }
        }
        if let id = row.titleID {
            Button("Open Title", systemImage: "film") { open(id) }
            Button("Open in Web UI", systemImage: "safari") {
                openURL(WebLink(title: "", path: "\(id.type.rawValue)/\(id.tmdbId)", systemImage: "safari").url(base: row.baseURL))
            }
        }
        Button("Copy Title", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.name }
        Divider()
        Button("Delete Request", systemImage: "trash", role: .destructive) { deleting = row }
    }

    private func approve() async { show(await model.approve(row)) }
    private func decline() async { show(await model.decline(row)) }
    private func retry() async { show(await model.retry(row)) }
    private func delete(_ row: SeerrRequestRow) async { show(await model.delete(row)) }

    private func show(_ result: SeerrActionResult) {
        switch result {
        case let .done(text): feedback.succeed(text)
        case let .failed(text): feedback.fail(text)
        case .cancelled: break
        }
    }
}

/// The small "4K" mark beside a request asked for in 4K.
struct FourKChip: View {
    var body: some View {
        Text("4K")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 4)
            .background(.quaternary, in: .rect(cornerRadius: 6, style: .continuous))
    }
}
