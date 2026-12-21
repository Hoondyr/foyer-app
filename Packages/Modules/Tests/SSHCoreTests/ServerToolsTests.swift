import Foundation
import Testing
@testable import SSHCore

@Suite struct ServerToolsTests {
    static let ps = """
          1 root 0.0 0.1 11000 /sbin/init splash
       4242 deploy 5.5 2.0 80000 /usr/bin/python3 app.py --port 8080
    @@hz 100
    1 (systemd) S 0 1 1 0 -1 4194560 100 0 0 0 1200 300 0 0 20 0 1 0 100 1000 200
    4242 (python3 app) S 1 4242 4242 0 -1 4194560 100 0 0 0 250 50 0 0 20 0 1 0 100 1000 200
    """

    @Test func parsesProcesses() throws {
        let rows = Processes.parse(Self.ps)
        try #require(rows.count == 2)
        #expect(rows[1].pid == 4242)
        #expect(rows[1].user == "deploy")
        #expect(rows[1].cpuSeconds == 3)
        #expect(rows[0].cpuSeconds == 15)
        #expect(rows[1].cpuPercent == 5.5)
        #expect(rows[1].memoryPercent == 2.0)
        #expect(rows[1].residentKB == 80000)
        #expect(rows[1].command == "/usr/bin/python3 app.py --port 8080")
        #expect(rows[1].name == "python3")
    }

    /// Real BusyBox 1.36 output of `ps -o pid,user,rss,args` (it has no CPU or memory columns).
    @Test func parsesBusyBox() throws {
        let rows = Processes.parse("PID   USER     RSS  COMMAND\n    1 root      10m /sbin/init\n  234 root      900 sh -c sleep 5\n@@hz 100\n")
        try #require(rows.count == 2)
        #expect(rows[0].residentKB == 10 * 1024)
        #expect(rows[0].cpuPercent == nil)
        #expect(rows[0].memoryPercent == nil)
        #expect(rows[1].command == "sh -c sleep 5")
    }

    @Test func liveCPUIsTopStyle() {
        let before = [ProcessRow(pid: 5, user: "a", cpuSeconds: 10, cpuPercent: 1, memoryPercent: 0, residentKB: 0, command: "x")]
        let now = [
            ProcessRow(pid: 5, user: "a", cpuSeconds: 13, cpuPercent: 1, memoryPercent: 0, residentKB: 0, command: "x"),
            ProcessRow(pid: 6, user: "a", cpuSeconds: 1, cpuPercent: 7, memoryPercent: 0, residentKB: 0, command: "y"),
        ]
        let live = Processes.withLiveCPU(previous: before, current: now, elapsed: 3)
        #expect(live[0].cpuPercent == 100)
        #expect(live[1].cpuPercent == 7)
    }

    @Test func sortsAndSearches() {
        let rows = Processes.parse(Self.ps)
        #expect(Processes.sorted(rows, by: .memory).first?.pid == 4242)
        #expect(Processes.sorted(rows, by: .cpu).first?.pid == 4242)
        #expect(Processes.filtered(rows, search: "PYTHON").map(\.pid) == [4242])
        #expect(Processes.filtered(rows, search: " ").count == 2)
    }

    @Test func killOutcomes() {
        #expect(Processes.killOutcome("@@exit 0") == .done)
        #expect(Processes.killOutcome("bash: kill: (99) - Operation not permitted\n@@exit 1") == .notPermitted)
        #expect(Processes.killOutcome("bash: kill: (99) - No such process\n@@exit 1") == .gone)
        #expect(Processes.killCommand(pid: 99, signal: .kill).contains("kill -KILL 99"))
        #expect(Processes.sudoKillCommand(pid: 99, signal: .term) == "sudo kill -TERM 99")
    }

    @Test func parsesAptUpdates() {
        let check = SystemUpdates.parse("@@manager apt\nListing...\nopenssl/jammy-updates 3.0.2-0ubuntu1.18 amd64 [upgradable from: 3.0.2-0ubuntu1.17]\n@@reboot")
        #expect(check.manager == .apt)
        #expect(check.updates == [PackageUpdate(name: "openssl", current: "3.0.2-0ubuntu1.17", available: "3.0.2-0ubuntu1.18")])
        #expect(check.restartRequired)
    }

    @Test func parsesDnfUpdates() {
        let check = SystemUpdates.parse("@@manager dnf\n\nkernel.x86_64  6.8.9-300.fc40  updates\nObsoleting Packages\ngrub2.noarch 1:2.06 updates\n")
        #expect(check.manager == .dnf)
        #expect(check.updates.map(\.name) == ["kernel"])
        #expect(check.updates.first?.available == "6.8.9-300.fc40")
        #expect(!check.restartRequired)
    }

    @Test func parsesPacmanUpdates() {
        let check = SystemUpdates.parse("@@manager pacman\nlinux 6.8.1 -> 6.8.2")
        #expect(check.updates == [PackageUpdate(name: "linux", current: "6.8.1", available: "6.8.2")])
    }

    @Test func noManager() {
        let check = SystemUpdates.parse("")
        #expect(check.manager == nil)
        #expect(check.updates.isEmpty)
    }

    @Test func upgradeAndPowerCommands() {
        #expect(SystemUpdates.upgradeCommand(.dnf, packages: [], asRoot: false) == "sudo dnf upgrade --exclude='kernel*'")
        #expect(SystemUpdates.upgradeCommand(.apt, packages: ["curl", "tzdata"], asRoot: false)
            == "sudo apt-get update && sudo apt-get install --only-upgrade 'curl' 'tzdata'")
        #expect(SystemUpdates.upgradeCommand(.pacman, packages: [], asRoot: false).hasPrefix("sudo pacman -Syu --ignore linux,linux-lts,"))
        #expect(Power.reboot.command(asRoot: false) == "sudo reboot")
        #expect(Power.shutDown.command(asRoot: false) == "sudo poweroff")
    }

    /// Root logins (Proxmox, minimal Debian) often have no sudo at all.
    @Test func rootSkipsSudo() {
        #expect(Power.reboot.command(asRoot: true) == "reboot")
        #expect(SystemUpdates.upgradeCommand(.apt, packages: ["curl"], asRoot: true) == "apt-get update && apt-get install --only-upgrade 'curl'")
    }

    /// Kernels are upgraded by hand only.
    @Test func upgradeAllLeavesKernelsOut() {
        let check = UpdateCheck(manager: .apt, updates: [
            PackageUpdate(name: "linux-image-amd64", current: "1", available: "2"),
            PackageUpdate(name: "linux-headers-6.1.0-28-amd64", current: nil, available: "2"),
            PackageUpdate(name: "proxmox-kernel-6.8", current: "1", available: "2"),
            PackageUpdate(name: "linux-firmware", current: "1", available: "2"),
            PackageUpdate(name: "curl", current: "1", available: "2"),
        ])
        #expect(SystemUpdates.appUpdates(check).map(\.name) == ["linux-firmware", "curl"])
        #expect(SystemUpdates.isKernel("kernel-core", manager: .dnf))
        #expect(!SystemUpdates.isKernel("podman", manager: .dnf))
        #expect(SystemUpdates.isKernel("linux-lts", manager: .pacman))
        #expect(!SystemUpdates.isKernel("linux-firmware", manager: .pacman))
    }

    @Test func upgradeRunsInTmuxWhenThereIsOne() {
        let line = SystemUpdates.terminalLine("sudo dnf upgrade")
        #expect(line.hasPrefix("sh -c 'if [ -z \"$TMUX\" ] && command -v tmux"))
        #expect(line.contains("exec tmux new-session -A -s foyer-upgrade "))
        #expect(line.contains("else sudo dnf upgrade; s=$?; echo; "))
        #expect(line.contains("Press Return to close"))
        // A failed upgrade says so, with its exit code.
        #expect(line.contains("Failed (exit %s)"))
    }

    @Test func failedDnfCheckIsAnError() {
        let check = SystemUpdates.parse("@@manager dnf\nError: Failed to download metadata for repo 'fedora'\n@@status 1")
        #expect(check.failure?.contains("Failed to download metadata") == true)
        #expect(check.updates.isEmpty)
    }

    @Test func dnfExit100MeansUpdates() {
        let check = SystemUpdates.parse("@@manager dnf\nkernel.x86_64  6.8.9-300.fc40  updates\n@@status 100")
        #expect(check.failure == nil)
        #expect(check.updates.count == 1)
    }

    @Test func checkupdatesExit2MeansNone() {
        let check = SystemUpdates.parse("@@manager pacman\n@@status 2")
        #expect(check.failure == nil)
        #expect(check.updates.isEmpty)
    }

    @Test func multiArchAptListedOnce() {
        let check = SystemUpdates.parse("@@manager apt\nlibc6/jammy-updates 2.35-0ubuntu3.9 amd64 [upgradable from: 2.35-0ubuntu3.8]\nlibc6/jammy-updates 2.35-0ubuntu3.9 i386 [upgradable from: 2.35-0ubuntu3.8]")
        #expect(check.updates.count == 1)
    }
}

/// Foyer's scripts run under `sh`, so a fish login shell can run them (#111, #123).
@Suite struct POSIXShellTests {
    @Test func wrapsInSh() {
        #expect(POSIXShell.command("echo $? ; ( true )") == "sh -c 'echo $? ; ( true )'")
    }

    @Test func quotesAQuote() {
        #expect(POSIXShell.command("echo 'a'") == #"sh -c 'echo '\''a'\'''"#)
    }

    /// fish reads `\\` inside single quotes as one backslash, so backslashes stay outside them.
    @Test func keepsBackslashesOutsideQuotes() {
        #expect(POSIXShell.quoted(#"a\nb"#) == #"'a'\\'nb'"#)
    }

    @Test func pasteableInstallCommandRunsUnderSh() {
        #expect(InstallCommand.pasteable(publicKey: "ssh-ed25519 AAAA foyer").hasPrefix("sh -c 'mkdir -p ~/.ssh"))
    }
}
