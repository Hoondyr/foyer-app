import Core
import SwiftUI

/// Home's card when there is only one machine: one line of facts,
/// four gauges, one line with network down and up and the container count, then the first
/// four tiles in the user's Edit Tiles order as shortcuts. Kept short on purpose. Tapping
/// the top part opens the full machine screen.
struct MachineHeroCard: View {
    let machine: MachineSummary
    /// The module's lines under the name: uptime, OS, CPU.
    let details: AnyView?
    let tiles: [MachineTile]
    /// The picked gauges (`HeroGauges`), and whether the tile shortcuts show.
    var gauges = HeroGauges()
    var showsTiles = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: MachineRoute(machine: machine)) {
                summary(machine.applyingLive(LiveMetricsCenter.shared.readings))
            }
            .buttonStyle(.plain)
            if showsTiles, !tiles.isEmpty {
                Divider()
                MachineTileGrid(tiles: tiles, limit: 4)
                    .transition(.identity)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .foyerCard()
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 16))
    }

    private func summary(_ machine: MachineSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    StatusDot(machine.status.tint)
                        .accessibilityLabel(machine.status.title)
                    Text(machine.name).font(.headline).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                if let details { details }
            }
            if machine.status == .up {
                HStack(alignment: .top) {
                    let specs = Self.gaugeSpecs(machine)
                    ForEach(gauges.shown(available: specs.map(\.key)), id: \.self) { key in
                        if let spec = specs.first(where: { $0.key == key }) {
                            ring(spec.title, value: spec.value, text: spec.text, level: spec.level)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                let docker = machine.docker ?? machine.joined.lazy.compactMap(\.docker).first
                if networkText(machine) != nil || docker != nil {
                    // One row when it fits, otherwise one line each.
                    ViewThatFits(in: .horizontal) {
                        HStack { traffic(machine, docker: docker, spaced: true) }
                        VStack(alignment: .leading, spacing: 4) { traffic(machine, docker: docker, spaced: false) }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                }
            } else if let lastSeen = machine.lastSeen {
                Text("Last seen \(lastSeen.formatted(.relative(presentation: .named)))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }

    /// One gauge the card can show.
    struct GaugeSpec {
        let key: String
        let title: String
        let value: Double
        let text: String
        let level: Double
    }

    /// The Gauges menu's choices, by name only (stable while the menu is open): the four
    /// system gauges, then each drive.
    static func gaugeOptions(_ machine: MachineSummary) -> [(key: String, title: String)] {
        [("cpu", "CPU"), ("memory", "Memory"), ("temp", "Temp"), ("load", "Load")]
            + machine.disks.map { (HeroGauges.diskKey($0.name), $0.name) }
    }

    /// Every gauge this machine can show, in menu order: CPU, Memory, Temp, Load, then each drive.
    static func gaugeSpecs(_ machine: MachineSummary) -> [GaugeSpec] {
        func percent(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) + "%" }
        var specs: [GaugeSpec] = []
        if let cpu = machine.cpu { specs.append(GaugeSpec(key: "cpu", title: "CPU", value: cpu / 100, text: percent(cpu), level: cpu)) }
        if let memory = machine.memory {
            specs.append(GaugeSpec(key: "memory", title: "Memory", value: memory / 100, text: percent(memory), level: memory))
        }
        if let temperature = machine.temperature {
            specs.append(GaugeSpec(key: "temp", title: "Temp", value: temperature / 100,
                                   text: temperature.formatted(.number.precision(.fractionLength(0))) + "°",
                                   level: temperature >= 85 ? 90 : temperature >= 70 ? 70 : 0))
        }
        if let load = machine.load {
            let share = machine.threads.map { load / Double(max($0, 1)) } ?? min(load, 1)
            specs.append(GaugeSpec(key: "load", title: "Load", value: share,
                                   text: load.formatted(.number.precision(.fractionLength(0...2))), level: share * 100))
        }
        for disk in machine.disks {
            // Drives use the Storage card's levels: orange from 80%, red from 90%.
            let level: Double = switch StorageLevel(percent: disk.percent) { case .critical: 90; case .warning: 70; case .normal: 0 }
            specs.append(GaugeSpec(key: HeroGauges.diskKey(disk.name), title: disk.name, value: disk.percent / 100,
                                   text: percent(disk.percent), level: level))
        }
        return specs
    }

    private func ring(_ label: String, value: Double, text: String, level: Double) -> some View {
        VStack(spacing: 4) {
            Gauge(value: min(max(value, 0), 1)) {
                Text(label)
            } currentValueLabel: {
                // Smaller than the gauge's own size, so values like 100% fit.
                Text(text).font(.caption.weight(.semibold)).monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(level < 65 ? .green : level < 85 ? .orange : .red)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }

    @ViewBuilder
    private func traffic(_ machine: MachineSummary, docker: DockerSummary?, spaced: Bool) -> some View {
        if let network = networkText(machine) {
            Label(network, systemImage: "network")
        }
        if spaced { Spacer(minLength: 12) }
        if let docker {
            Label(dockerText(docker), systemImage: "shippingbox")
                .foregroundStyle(docker.unhealthy + docker.failed > 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
    }

    /// "↓ 1.1 MB/s ↑ 80 KB/s", or the combined rate when the split is missing.
    private func networkText(_ machine: MachineSummary) -> String? {
        func rate(_ bytes: Double) -> String { Int64(bytes).formatted(.byteCount(style: .file)) + "/s" }
        if let down = machine.networkDown, let up = machine.networkUp { return "↓ \(rate(down))  ↑ \(rate(up))" }
        return machine.networkBytesPerSecond.map(rate)
    }

    /// "21 of 23 containers running", with trouble named. Stacks live on their own tile.
    private func dockerText(_ docker: DockerSummary) -> String {
        let total = docker.running + docker.stopped
        var parts = [docker.stopped > 0 ? "\(docker.running) of \(total) containers running" : "\(docker.running) \(docker.running == 1 ? "container" : "containers") running"]
        if docker.unhealthy > 0 { parts.append("\(docker.unhealthy) unhealthy") }
        if docker.failed > 0 { parts.append("\(docker.failed) failed") }
        return parts.joined(separator: " · ")
    }
}
