import BeszelCore
import Core
import SharedUI
import SwiftUI

/// One machine: a one-line header, then tiles for its screens, so the
/// screen stays uncluttered. Beszel's own tiles are Charts, Fans
/// and Batteries, its read-only Containers list and Alerts; other modules add theirs.
struct MachineScreen: View {
    let machine: MachineSummary
    let instance: ServiceInstance
    @State private var model: MachineDetailModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.machineTiles) private var joinedTiles

    init(machine: MachineSummary, instance: ServiceInstance, client: any BeszelServicing) {
        self.machine = machine
        self.instance = instance
        let saved = UserDefaults.standard.string(forKey: "beszel.chartRange").flatMap(ChartRange.init(rawValue:)) ?? .hour
        _model = State(initialValue: MachineDetailModel(systemID: machine.id.key, client: client, range: saved))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                MachineTileGrid(tiles: tiles)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .machineScreenChrome(title: machine.name)
        .task { await model.load() }
        .refreshable {
            await model.load()
        }
    }

    private var tiles: [MachineTile] {
        let parts = model.deviceDetails
        var tiles = [MachineTile(id: "beszel.charts", title: "Charts", systemImage: "chart.xyaxis.line", badge: model.range.title,
                                 order: .charts, destination: AnyView(ChartsScreen(machine: machine, model: model)))]
        if !parts.fans.isEmpty || !parts.batteries.isEmpty {
            tiles.append(MachineTile(id: "beszel.fans", title: "Fans", systemImage: "fan", order: .other,
                                     destination: AnyView(FansDetailScreen(model: model))))
        }
        // Portainer's Containers tile replaces Beszel's read-only list when it's joined.
        if !parts.containers.isEmpty, !joinedTiles.contains(where: { $0.order == .containers }) {
            tiles.append(MachineTile(id: "beszel.containers", title: "Containers", systemImage: "shippingbox", badge: "\(parts.containers.count)",
                                     order: .containers, destination: AnyView(ContainersDetailScreen(model: model))))
        }
        if let alerts = model.alerts.value, !alerts.isEmpty {
            let triggered = alerts.filter(\.triggered).count
            tiles.append(MachineTile(id: "beszel.alerts", title: "Alerts", systemImage: "bell",
                                     badge: triggered > 0 ? "\(triggered) triggered" : "\(alerts.count)", troubled: triggered > 0,
                                     order: .other, destination: AnyView(AlertsScreen(alerts: alerts))))
        }
        return tiles + joinedTiles
    }

    @ViewBuilder private var header: some View {
        MachineHeader(machine: machine) {
            MachineFactLines(machine: machine, details: model.details.value ?? nil)
        }
    }
}

/// Uptime, OS and kernel, and CPU: the lines under a machine's name.
struct MachineFactLines: View {
    let machine: MachineSummary
    let details: SystemDetails?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let uptime = machine.uptime {
                Text("Up \(Duration.seconds(uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let os = details?.osName {
                Text([os, details?.kernel].compactMap(\.self).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
            }
            if let cpu = details?.cpuModel {
                let counts = [details?.cores.map { "\($0) cores" }, details?.threads.map { "\($0) threads" }].compactMap(\.self).joined(separator: ", ")
                Text(counts.isEmpty ? cpu : "\(cpu) · \(counts)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// The machine's charts over a chosen range; each opens its detail screen.
struct ChartsScreen: View {
    let machine: MachineSummary
    let model: MachineDetailModel
    @AppStorage("beszel.chartRange") private var savedRange = ChartRange.hour.rawValue

    var body: some View {
        let records = model.stats.value ?? []
        let parts = model.deviceDetails
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Range", selection: Binding(get: { model.range }, set: { range in
                    savedRange = range.rawValue
                    Task { await model.setRange(range) }
                })) {
                    ForEach(ChartRange.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if case let .failed(error, _) = model.stats {
                    Label(error.userMessage, systemImage: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if case .loading(previous: nil) = model.stats {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                }

                NavigationLink { CPUDetailScreen(model: model) } label: {
                    MetricChart(title: "CPU", points: ChartSeries.cpu(records), unit: .percent, maxPercent: true)
                }
                NavigationLink { MemoryDetailScreen(model: model) } label: {
                    MetricChart(title: "Memory", points: ChartSeries.memoryPercent(records), unit: .percent, maxPercent: true)
                }
                NavigationLink { DisksDetailScreen(model: model) } label: {
                    MetricChart(title: "Disk", points: ChartSeries.diskPercent(records), unit: .percent, maxPercent: true)
                }
                NavigationLink { DisksDetailScreen(model: model) } label: {
                    MetricChart(title: "Disk I/O", points: ChartSeries.diskIO(records), unit: .bytesPerSecond)
                }
                NavigationLink { NetworkDetailScreen(model: model) } label: {
                    MetricChart(title: "Network", points: ChartSeries.network(records), unit: .bytesPerSecond)
                }
                if !parts.sensors.isEmpty {
                    NavigationLink { SensorsDetailScreen(model: model) } label: {
                        MetricChart(title: "Temperatures", points: ChartSeries.temperatures(records), unit: .celsius)
                    }
                }
                if !parts.gpus.isEmpty {
                    NavigationLink { GPUDetailScreen(model: model) } label: {
                        MetricChart(title: "GPU", points: ChartSeries.gpu(records), unit: .percent, maxPercent: true)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
    }
}

/// Beszel's alerts for this machine, read only.
struct AlertsScreen: View {
    let alerts: [BeszelAlert]

    var body: some View {
        List(alerts) { alert in
            HStack {
                Image(systemName: alert.triggered ? "xmark.circle.fill" : "checkmark.circle")
                    .foregroundStyle(alert.triggered ? .red : .secondary)
                Text(alert.name)
                Spacer()
                if let value = alert.value {
                    Text("Above \(value.formatted())" + (alert.minutes.map { " for \($0.formatted()) min" } ?? ""))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Alerts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row that opens a detail screen.
struct DetailLink<Destination: View>: View {
    let title: String
    let systemImage: String
    let value: String?
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if let value { Text(value).foregroundStyle(.secondary).monospacedDigit() }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
    }
}

/// The fact lines for Home's machine card: loads the machine's details once.
struct MachineFacts: View {
    let machine: MachineSummary
    let client: any BeszelServicing
    @State private var details: SystemDetails?

    private var uptime: String? {
        machine.uptime.map { "Up " + Duration.seconds($0).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)) }
    }

    var body: some View {
        // One line on Home's card, so it stays short: uptime and OS.
        Text([uptime, details?.osName].compactMap(\.self).joined(separator: " · "))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .task(id: machine.id.key) {
                if details == nil, let loaded = try? await client.details(system: machine.id.key) { details = loaded }
            }
    }
}

/// The Charts screen opened from Home, with a model of its own.
struct ChartsEntry: View {
    let machine: MachineSummary
    @State private var model: MachineDetailModel

    init(machine: MachineSummary, client: any BeszelServicing, range: ChartRange) {
        self.machine = machine
        _model = State(initialValue: MachineDetailModel(systemID: machine.id.key, client: client, range: range))
    }

    var body: some View {
        ChartsScreen(machine: machine, model: model)
            .task { await model.load() }
    }
}
