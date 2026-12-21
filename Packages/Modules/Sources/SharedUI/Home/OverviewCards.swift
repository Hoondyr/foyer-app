import Core
import Observation
import SwiftUI

/// The status board and health warnings share one load (each server's status call returns
/// both). Home owns it, so both cards show one answer, every 30 seconds while on screen.
@MainActor
@Observable
final class OverviewHost {
    private(set) var model: OverviewModel?
    @ObservationIgnored private var loadedFor: [InstanceLoadKey]?

    /// Builds a new model when servers changed; returns it for loading.
    func model(for key: [InstanceLoadKey], environment: AppEnvironment) -> OverviewModel {
        if let model, loadedFor == key { return model }
        let fresh = OverviewModel(servers: environment.overviewServers(), connections: environment.context.connections,
                                  prober: environment.prober)
        model = fresh
        loadedFor = key
        return fresh
    }
}

/// The *arr health warnings; hidden when there are none.
struct WarningsCard: View {
    let host: OverviewHost

    var body: some View {
        if let warnings = host.model?.warnings, !warnings.isEmpty {
            HealthWarningList(warnings: warnings)
        }
    }
}

/// One row per server: whether it answered, how fast, its version and updates.
struct StatusCard: View {
    let host: OverviewHost
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if let model = host.model {
            if !model.rows.isEmpty {
                StatusBoard(rows: model.rows)
            } else if !model.loaded, !environment.enabledInstances().isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }
}

/// Quick Links and its editor, owned by Home so the toolbar's Add Link always reaches it.
@MainActor
@Observable
final class QuickLinksHost {
    var links = QuickLinkList.load(from: .standard) {
        didSet { if links != oldValue { links.save(to: .standard) } }
    }
    var editing: QuickLinkEditor.Mode?
}

/// The Quick Links grid; Add and Edit open the editor that Home presents.
struct QuickLinksCard: View {
    @Bindable var host: QuickLinksHost
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            QuickLinksGrid(list: $host.links, onAdd: { host.editing = .add }, onEdit: { host.editing = .edit($0) })
            if environment.enabledInstances().isEmpty {
                Text("Add your servers in Settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
