import Core
import SwiftUI

/// One bar per drive from Beszel, coloured by how full it is. Long-press the card to pick
/// which drives show.
struct StorageCard: View {
    /// The merged machine cards Home shows; drives come from the ones that are up.
    let machines: [MachineSummary]
    @AppStorage("home.hiddenDrives") private var hidden = HiddenDrives()

    var body: some View {
        let drives = StorageDrive.drives(from: machines, hidden: hidden.ids)
        if !drives.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Storage")
                VStack(spacing: 0) {
                    ForEach(Array(drives.enumerated()), id: \.element.id) { index, drive in
                        if index > 0 { Divider().padding(.leading, 16) }
                        StorageRow(drive: drive)
                    }
                }
                .foyerCard()
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 16))
                .contextMenu { driveMenu(shown: drives.map(\.id)) }
            }
        }
    }

    /// A switch per drive, grouped by machine. The last drive shown can't be turned off, so
    /// the card (and this menu) never disappears.
    @ViewBuilder private func driveMenu(shown: [String]) -> some View {
        ForEach(machines.filter { $0.status == .up && !$0.disks.isEmpty }) { machine in
            Section(machine.name) {
                ForEach(machine.disks, id: \.name) { disk in
                    let id = StorageDrive.id(machine: machine.id, disk: disk.name)
                    Toggle(disk.name, systemImage: "internaldrive", isOn: Binding(
                        get: { !hidden.ids.contains(id) },
                        set: { show in
                            if show { hidden.ids.remove(id) } else { hidden.ids.insert(id) }
                        }
                    ))
                    .disabled(shown == [id])
                }
            }
        }
    }
}

private struct StorageRow: View {
    let drive: StorageDrive

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Text(drive.machineName).fontWeight(.semibold)) · \(drive.diskName)")
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(drive.sizeText ?? "\(Int(drive.percent.rounded()))% used")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ProgressView(value: min(max(drive.percent, 0), 100), total: 100)
                .tint(drive.level.color)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int(drive.percent.rounded())) percent used")
    }
}

extension StorageLevel {
    var color: Color {
        switch self {
        case .normal: .accentColor
        case .warning: .orange
        case .critical: .red
        }
    }
}
