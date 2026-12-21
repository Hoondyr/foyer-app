import Foundation

/// How full a drive is: the bar is the tint below 80%, orange from 80% and red from 90%.
public enum StorageLevel: Sendable, Hashable {
    case normal, warning, critical

    public init(percent: Double) {
        self = percent >= 90 ? .critical : percent >= 80 ? .warning : .normal
    }
}

/// One drive on Home's Storage card.
public struct StorageDrive: Identifiable, Hashable, Sendable {
    /// Server, machine and drive, so "Root" on two machines are two drives.
    public let id: String
    public let machineName: String
    public let diskName: String
    public let percent: Double
    public let sizeText: String?
    public var level: StorageLevel { StorageLevel(percent: percent) }

    public static func id(machine: MachineID, disk: String) -> String {
        "\(machine.server.uuidString)|\(machine.key)|\(disk)"
    }

    /// Every drive of every machine that is up, in machine then disk order, minus the hidden ones.
    public static func drives(from machines: [MachineSummary], hidden: Set<String>) -> [StorageDrive] {
        machines.filter { $0.status == .up }.flatMap { machine in
            machine.disks.compactMap { disk -> StorageDrive? in
                let id = id(machine: machine.id, disk: disk.name)
                guard !hidden.contains(id) else { return nil }
                return StorageDrive(id: id, machineName: machine.name, diskName: disk.name, percent: disk.percent,
                                    sizeText: sizeText(usedGB: disk.usedGB, totalGB: disk.totalGB))
            }
        }
    }

    /// "48 of 250 GB", or in TB from a 1000 GB drive up ("7.1 of 10 TB").
    public static func sizeText(usedGB: Double?, totalGB: Double?) -> String? {
        guard let usedGB, let totalGB else { return nil }
        if totalGB >= 1000 {
            let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...2))
            return "\((usedGB / 1000).formatted(style)) of \((totalGB / 1000).formatted(style)) TB"
        }
        return "\(Int(usedGB.rounded())) of \(Int(totalGB.rounded())) GB"
    }
}
