import Core
import SwiftUI
import UIKit

/// The *arr warnings from System › Status. Tapping one opens the app's own screen for it when its
/// module has one (Prowlarr's indexer warnings), else the web UI page where it's fixed.
struct HealthWarningList: View {
    let warnings: [HealthWarning]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @Environment(\.homePush) private var push

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Warnings").font(.headline)
            ForEach(warnings) { warning in
                Button { open(warning) } label: { HealthWarningCard(warning: warning) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open Fix Page", systemImage: "wrench.and.screwdriver") { openFix(warning) }
                        if let wiki = warning.wikiURL {
                            Button("Learn More", systemImage: "book") { openURL(wiki) }
                        }
                        Button("Copy Message", systemImage: "doc.on.doc") { UIPasteboard.general.string = warning.message }
                    }
            }
        }
    }

    private func open(_ warning: HealthWarning) {
        if let instance = environment.instances.instances.first(where: { $0.id == warning.server.id }),
           let route = environment.registry.module(for: instance.kindID)?.warningRoute(for: warning, instance: instance) {
            push(route)
        } else {
            openFix(warning)
        }
    }

    private func openFix(_ warning: HealthWarning) {
        guard let instance = environment.instances.instances.first(where: { $0.id == warning.server.id }) else { return }
        let base = environment.activeRoutes[instance.id] ?? instance.baseURL
        let page = WebLink(title: "Open Fix Page", path: HealthWarning.fixPath(source: warning.source, kindID: instance.kindID), systemImage: "wrench.and.screwdriver")
        openURL(page.url(base: base))
    }
}

struct HealthWarningCard: View {
    let warning: HealthWarning

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(colour)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(warning.message)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                Text(warning.server.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foyerCard()
        .contentShape(.rect)
    }

    private var symbol: String {
        switch warning.level {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .notice: "info.circle.fill"
        }
    }

    private var colour: Color {
        switch warning.level {
        case .error: .red
        case .warning: .orange
        case .notice: .blue
        }
    }
}
