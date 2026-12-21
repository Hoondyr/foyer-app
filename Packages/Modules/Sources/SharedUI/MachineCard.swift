import Core
import SwiftUI

/// One machine on Home: status, load bars, temperature and uptime.
struct MachineCard: View {
    let machine: MachineSummary
    /// The disks this card shows, from the user's choice.
    var disks: [DiskUsage] = []

    var body: some View {
        // Live numbers over SSH, when the machine has a host and they're coming in.
        let machine = machine.applyingLive(LiveMetricsCenter.shared.readings)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusDot(machine.status.tint)
                    .accessibilityLabel(machine.status.title)
                Text(machine.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if machine.status == .up {
                VStack(spacing: 6) {
                    if let cpu = machine.cpu { UsageBar(label: "CPU", percent: cpu, labelWidth: labelWidth) }
                    if let memory = machine.memory { UsageBar(label: "Mem", percent: memory, labelWidth: labelWidth) }
                    if diskBars.isEmpty, let disk = machine.disk {
                        UsageBar(label: "Disk", percent: disk, labelWidth: labelWidth)
                    }
                    ForEach(diskBars, id: \.name) { disk in
                        UsageBar(label: diskLabel(disk), percent: disk.percent, labelWidth: labelWidth)
                    }
                }
                if let temperature = machine.temperature {
                    Label(temperature.formatted(.number.precision(.fractionLength(0))) + "°", systemImage: "thermometer.medium")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let docker = machine.docker {
                DockerLine(docker: docker)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .foyerCard()
        .contentShape(.rect(cornerRadius: 16))
    }

    private var diskBars: [DiskUsage] { disks }

    /// Just the main disk keeps today's "Disk" label; otherwise each bar is named.
    private func diskLabel(_ disk: DiskUsage) -> String {
        diskBars.count == 1 && disk.name == "Root" ? "Disk" : disk.name
    }

    /// Room for disk names such as "Parity1"; CPU and Mem line up with them.
    private var labelWidth: CGFloat {
        diskBars.contains { diskLabel($0).count > 4 } ? 64 : 34
    }

    private var subtitle: String {
        switch machine.status {
        case .up:
            if let uptime = machine.uptime { return "up " + Self.duration(uptime) }
            return "Up"
        case .down:
            if let lastSeen = machine.lastSeen {
                return "Last seen " + lastSeen.formatted(.relative(presentation: .named))
            }
            return "Down"
        default:
            return machine.status.title
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let days = Int(seconds / 86_400)
        if days >= 1 { return days == 1 ? "1 day" : "\(days) days" }
        let hours = Int(seconds / 3600)
        if hours >= 1 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        let minutes = max(1, Int(seconds / 60))
        return minutes == 1 ? "1 min" : "\(minutes) min"
    }
}

/// A labelled percentage bar: green under 65 %, orange under 85 %, red above.
struct UsageBar: View {
    let label: String
    let percent: Double
    var labelWidth: CGFloat = 34

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: labelWidth, alignment: .leading)
            ProgressView(value: min(max(percent, 0), 100), total: 100)
                .tint(tint)
            Text(percent.formatted(.number.precision(.fractionLength(0))) + "%")
                .font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
    }

    private var tint: Color {
        percent < 65 ? .green : percent < 85 ? .orange : .red
    }
}

extension MachineStatus {
    /// Coloured as Beszel's web UI does.
    var tint: Color {
        switch self {
        case .up: .green
        case .down: .red
        case .pending: .orange
        case .paused, .unknown: .gray
        }
    }

    var title: String {
        switch self {
        case .up: "Up"
        case .down: "Down"
        case .paused: "Paused"
        case .pending: "Pending"
        case .unknown: "Unknown"
        }
    }
}

/// "23 running · 2 stopped", red with an X when a container is unhealthy or failed.
struct DockerLine: View {
    let docker: DockerSummary

    var body: some View {
        Label(text, systemImage: docker.isTroubled ? "xmark.circle.fill" : "shippingbox")
            .font(.footnote)
            .foregroundStyle(docker.isTroubled ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }

    private var text: String {
        var parts = ["\(docker.running) running", "\(docker.stopped) stopped"]
        if docker.unhealthy > 0 { parts.append("\(docker.unhealthy) unhealthy") }
        if docker.failed > 0 { parts.append("\(docker.failed) failed") }
        return parts.joined(separator: " · ")
    }
}
