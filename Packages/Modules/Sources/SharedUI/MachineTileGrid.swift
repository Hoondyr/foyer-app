import Core
import SwiftUI

/// The machine screen's tiles, three to a row, each opening its own screen. Long-press a
/// tile to hide it or to edit the layout (shown tiles and their order, for every machine).
public struct MachineTileGrid: View {
    let tiles: [MachineTile]
    @State private var store = TileLayoutStore.shared
    @State private var editing = false
    /// A tile's chooser on screen (the Terminal picker), and the screen it opened.
    @State private var choosing: Shown?
    @State private var pushed: Shown?
    @State private var pendingPush: Shown?

    /// A view to show, by identity (`AnyView` isn't Hashable).
    struct Shown: Identifiable, Hashable {
        let id = UUID()
        let view: AnyView
        static func == (a: Shown, b: Shown) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    @ViewBuilder private func menu(for tile: MachineTile) -> some View {
        Button("Hide \(tile.title)", systemImage: "eye.slash") {
            store.update { $0.hide(tile.key) }
        }
        Button("Edit Tiles", systemImage: "square.grid.2x2") { editing = true }
        // A tile's own items, such as Close Session, are destructive: last, after a divider.
        if let menu = tile.menu {
            Divider()
            menu
        }
    }

    /// At most this many tiles, small and four to a row (Home's machine card shortcuts).
    let limit: Int?

    public init(tiles: [MachineTile], limit: Int? = nil) {
        self.tiles = tiles
        self.limit = limit
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: limit == nil ? 12 : 8), count: limit == nil ? 3 : 4)
    }

    public var body: some View {
        let arranged = store.arrange(tiles)
        // A stable container, so hiding the last tile doesn't close the Edit Tiles sheet.
        VStack(spacing: 0) {
            let shown = limit.map { Array(arranged.shown.prefix($0)) } ?? arranged.shown
            if shown.isEmpty {
                Button("Show Tiles", systemImage: "square.grid.2x2") { editing = true }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: columns, spacing: limit == nil ? 12 : 8) {
                    ForEach(shown) { tile in
                        // Same menu on Home's shortcuts as on the machine screen (Close Session and so on).
                        link(tile).contextMenu { menu(for: tile) }
                    }
                }
            }
        }
        .sheet(isPresented: $editing) {
            EditTilesSheet(tiles: tiles, store: store)
        }
        .sheet(item: $choosing, onDismiss: {
            pushed = pendingPush
            pendingPush = nil
        }) { shown in
            shown.view
                .presentationDetents([.medium, .large])
        }
        .navigationDestination(item: $pushed) { shown in
            shown.view
        }
    }

    /// A plain link, or, for a tile with a chooser, a button that asks the chooser first.
    @ViewBuilder private func link(_ tile: MachineTile) -> some View {
        if let chooser = tile.chooser {
            Button {
                let open: @MainActor (AnyView) -> Void = { view in
                    // Pushed once the sheet has gone (onDismiss), so the push isn't lost under it.
                    // A second tap while it goes down is ignored.
                    guard pendingPush == nil else { return }
                    if choosing != nil {
                        pendingPush = Shown(view: view)
                        choosing = nil
                    } else {
                        pushed = Shown(view: view)
                    }
                }
                if let view = chooser(open) {
                    choosing = Shown(view: view)
                } else {
                    pushed = Shown(view: tile.destination)
                }
            } label: {
                MachineTileView(tile: tile, compact: limit != nil)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink { tile.destination } label: { MachineTileView(tile: tile, compact: limit != nil) }
                .buttonStyle(.plain)
        }
    }
}

/// Every tile with a switch to show it and a handle to drag it into place.
struct EditTilesSheet: View {
    let tiles: [MachineTile]
    let store: TileLayoutStore
    @Environment(\.dismiss) private var dismiss

    /// All tiles in the user's order, hidden ones included.
    private var ordered: [MachineTile] {
        let arranged = MachineTile.arranged(tiles)
        let byKey = Dictionary(arranged.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = arranged.map(\.key).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return TileLayout(order: store.layout.order).arrange(keys: keys).shown.compactMap { byKey[$0] }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ordered, id: \.key) { tile in
                        Toggle(isOn: Binding(
                            get: { !store.layout.hidden.contains(tile.key) },
                            set: { shown in store.update { shown ? $0.show(tile.key) : $0.hide(tile.key) } }
                        )) {
                            Label(tile.title, systemImage: tile.systemImage)
                        }
                    }
                    .onMove { source, destination in
                        let keys = ordered.map(\.key)
                        store.update { $0.move(keys: keys, from: source, to: destination) }
                    }
                } footer: {
                    Text("Turn tiles on or off and drag them into order. The same layout is used on every machine.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Tiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MachineTileView: View {
    let tile: MachineTile
    var compact = false

    var body: some View {
        if compact { small } else { large }
    }

    /// Home's shortcut chip: icon and title, centred, with no badge.
    private var small: some View {
        VStack(spacing: 4) {
            Image(systemName: tile.systemImage)
                .font(.title3)
                .foregroundStyle(tile.troubled ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                .frame(height: 24)
            Text(tile.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .center)
        .overlay(alignment: .topTrailing) {
            if let accessory = tile.accessory { accessory.padding(4) }
        }
        .background(.fill.tertiary, in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityValue(tile.badge ?? "")
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: tile.systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(height: 28)
            Spacer(minLength: 0)
            Text(tile.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                if tile.troubled {
                    Image(systemName: "xmark.circle.fill")
                }
                Text(tile.badge ?? " ")
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(tile.troubled ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            if let accessory = tile.accessory { accessory.padding(8) }
        }
        .foyerCard()
        .contentShape(.rect(cornerRadius: 16))
    }
}

/// The machine screen's one-line header: status, CPU and memory; extra lines under it.
public struct MachineHeader<Extra: View>: View {
    let machine: MachineSummary
    let extra: Extra

    public init(machine: MachineSummary, @ViewBuilder extra: () -> Extra) {
        self.machine = machine
        self.extra = extra()
    }

    public var body: some View {
        let machine = machine.applyingLive(LiveMetricsCenter.shared.readings)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StatusDot(machine.status == .up ? Color.green : machine.status == .down ? .red : .gray)
                Text(machine.status == .up ? "Up" : machine.status.rawValue.capitalized)
                if let cpu = machine.cpu {
                    Text("· \(cpu.formatted(.number.precision(.fractionLength(0))))% CPU").monospacedDigit()
                }
                if let memory = machine.memory {
                    Text("· \(memory.formatted(.number.precision(.fractionLength(0))))% RAM").monospacedDigit()
                }
                if let temperature = machine.temperature {
                    Text("· \(temperature.formatted(.number.precision(.fractionLength(0))))°C").monospacedDigit()
                }
            }
            .font(.subheadline)
            extra
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension MachineHeader where Extra == EmptyView {
    public init(machine: MachineSummary) {
        self.init(machine: machine) { EmptyView() }
    }
}
