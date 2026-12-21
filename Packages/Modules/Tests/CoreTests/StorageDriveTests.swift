import Foundation
import Testing
@testable import Core

@Suite struct StorageDriveTests {
    let server = UUID()

    func machine(_ key: String, _ name: String, status: MachineStatus = .up, disks: [DiskUsage]) -> MachineSummary {
        MachineSummary(id: MachineID(server: server, key: key), name: name, status: status, disks: disks, kindID: "beszel", serverName: "Hub")
    }

    @Test func levels() {
        #expect(StorageLevel(percent: 79.9) == .normal)
        #expect(StorageLevel(percent: 80) == .warning)
        #expect(StorageLevel(percent: 89.9) == .warning)
        #expect(StorageLevel(percent: 90) == .critical)
    }

    @Test func sizeText() {
        #expect(StorageDrive.sizeText(usedGB: 48, totalGB: 250) == "48 of 250 GB")
        #expect(StorageDrive.sizeText(usedGB: 7100, totalGB: 10000) == "7.1 of 10 TB")
        #expect(StorageDrive.sizeText(usedGB: 950, totalGB: 2000) == "0.95 of 2 TB")
        #expect(StorageDrive.sizeText(usedGB: nil, totalGB: 250) == nil)
        #expect(StorageDrive.sizeText(usedGB: 48, totalGB: nil) == nil)
    }

    @Test func drivesKeyByMachine() {
        let machines = [machine("a", "nas", disks: [DiskUsage(name: "Root", percent: 40)]),
                        machine("b", "pi", disks: [DiskUsage(name: "Root", percent: 20)])]
        let hiddenID = "\(server.uuidString)|a|Root"
        let drives = StorageDrive.drives(from: machines, hidden: [hiddenID])
        #expect(drives.map(\.machineName) == ["pi"])
        #expect(StorageDrive.drives(from: machines, hidden: []).map(\.id) == [hiddenID, "\(server.uuidString)|b|Root"])
    }

    @Test func drivesSkipDownMachines() {
        let machines = [machine("a", "nas", status: .down, disks: [DiskUsage(name: "Root", percent: 40)])]
        #expect(StorageDrive.drives(from: machines, hidden: []).isEmpty)
    }

    @Test func driveCarriesSizesAndLevel() throws {
        let machines = [machine("a", "nas", disks: [DiskUsage(name: "media", percent: 92, usedGB: 9200, totalGB: 10000)])]
        let drive = try #require(StorageDrive.drives(from: machines, hidden: []).first)
        #expect(drive.diskName == "media")
        #expect(drive.sizeText == "9.2 of 10 TB")
        #expect(drive.level == .critical)
    }
}
