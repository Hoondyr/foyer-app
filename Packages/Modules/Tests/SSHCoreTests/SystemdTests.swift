import Foundation
import Testing
@testable import SSHCore

@Suite struct SystemdTests {
    static let list = """
    @@units
    ● nginx.service                 loaded    failed   failed  A high performance web server
    ssh.service                     loaded    active   running OpenBSD Secure Shell server
    getty@tty1.service              loaded    active   running Getty on tty1
    apt-daily.timer                 loaded    active   waiting Daily apt download activities
    docker.socket                   loaded    inactive dead    Docker Socket for the API
    @@files
    nginx.service                   enabled         enabled
    ssh.service                     enabled         enabled
    getty@.service                  enabled         enabled
    apt-daily.timer                 enabled         enabled
    docker.socket                   disabled        enabled
    bluetooth.service               masked          enabled
    old.service                     disabled        enabled
    """

    @Test func listParsesUnitsAndFiles() throws {
        let units = try #require(Systemd.parse(Self.list)).units
        #expect(units.map(\.name) == ["nginx.service", "ssh.service", "getty@tty1.service", "apt-daily.timer", "docker.socket",
                                      "bluetooth.service", "old.service"])
        let nginx = units[0]
        #expect(nginx.isFailed && nginx.kind == .service && nginx.description == "A high performance web server")
        #expect(nginx.fileState == "enabled")
        #expect(units[2].kind == .service && units[2].isActive)
        #expect(units[3].kind == .timer && units[3].sub == "waiting")
        #expect(units[4].fileState == "disabled" && units[4].isInactive)
        #expect(units[5].isMasked && !units[5].isInactive)
        #expect(units[6].isInactive && units[6].fileState == "disabled")
    }

    @Test func systemctlThatCantList() throws {
        let notBooted = "@@units\nSystem has not been booted with systemd as init system (PID 1). Can't operate.\nFailed to connect to bus: Host is down\n@@status 1\n@@files\n"
        let list = try #require(Systemd.parse(notBooted))
        #expect(list.units.isEmpty)
        #expect(list.problem == "System has not been booted with systemd as init system (PID 1). Can't operate. Failed to connect to bus: Host is down")
        #expect(try #require(Systemd.parse(Self.list + "\n")).problem == nil)
        #expect(Systemd.listCommand(user: true).contains("2>&1; echo \"@@status $?\"; "))
        // A masked unit that also failed counts once, as masked.
        let masked = SystemdUnit(name: "a.service", load: "masked", active: "failed", sub: "failed", description: "", fileState: "masked")
        #expect(!masked.isFailed && masked.isMasked)
    }

    @Test func noSystemd() {
        #expect(Systemd.parse("@@none\n@@units\n@@files\n") == nil)
        #expect(Systemd.listCommand(user: false).hasPrefix("command -v systemctl >/dev/null 2>&1 || echo @@none; "))
        #expect(Systemd.listCommand(user: true).contains("systemctl --user list-units --all"))
        #expect(Systemd.listCommand(user: false).hasSuffix("; true"))
    }

    @Test func countsAndFilters() throws {
        let units = try #require(Systemd.parse(Self.list)).units
        let counts = SystemdCounts(units)
        #expect(counts.active == 3 && counts.failed == 1 && counts.inactive == 2 && counts.masked == 1)
        #expect(Systemd.filtered(units, kind: .timer, state: nil, search: "").map(\.name) == ["apt-daily.timer"])
        #expect(Systemd.filtered(units, kind: nil, state: .failed, search: "").map(\.name) == ["nginx.service"])
        #expect(Systemd.filtered(units, kind: .service, state: nil, search: "SECURE").map(\.name) == ["ssh.service"])
    }

    @Test func showParses() throws {
        let output = """
        Id=nginx.service
        Description=A high performance web server
        LoadState=loaded
        ActiveState=inactive
        SubState=dead
        UnitFileState=enabled
        MainPID=0
        MemoryCurrent=[not set]
        ActiveEnterTimestamp=
        FragmentPath=/lib/systemd/system/nginx.service
        DropInPaths=/etc/systemd/system/nginx.service.d/a.conf /etc/systemd/system/nginx.service.d/b.conf
        """
        let details = try #require(Systemd.parseShow(output))
        #expect(details.pid == nil && details.memory == nil && details.started == nil)
        #expect(details.path == "/lib/systemd/system/nginx.service")
        #expect(details.dropIns.count == 2)
        let running = try #require(Systemd.parseShow("Id=ssh.service\nActiveState=active\nMainPID=812\nMemoryCurrent=5242880\nActiveEnterTimestamp=Fri 2026-12-18 09:00:01 UTC\nDropInPaths=\n"))
        #expect(running.pid == 812 && running.memory == 5_242_880 && running.started == "Fri 2026-12-18 09:00:01 UTC")
        #expect(running.dropIns.isEmpty)
        #expect(Systemd.parseShow("MemoryCurrent=18446744073709551615\nId=a.service\n")?.memory == nil)
        #expect(Systemd.parseShow("") == nil)
        #expect(Systemd.showCommand(unit: "it's.service", user: false).contains("show 'it'\\''s.service'"))
    }

    static func details(active: String, fileState: String, load: String = "loaded", id: String = "nginx.service") -> UnitDetails {
        UnitDetails(id: id, description: "", load: load, active: active, sub: "", fileState: fileState, pid: nil, memory: nil,
                    started: nil, path: nil, dropIns: [])
    }

    @Test func actionsForStates() {
        #expect(Systemd.actions(for: Self.details(active: "active", fileState: "enabled")) == [.restart, .reload, .stop, .disable, .mask])
        #expect(Systemd.actions(for: Self.details(active: "inactive", fileState: "disabled")) == [.start, .enable, .mask])
        #expect(Systemd.actions(for: Self.details(active: "active", fileState: "static", id: "a.timer")) == [.restart, .stop, .mask])
        #expect(Systemd.actions(for: Self.details(active: "inactive", fileState: "masked", load: "masked")) == [.unmask])
        #expect(UnitAction.stop.isDestructive && UnitAction.mask.isDestructive && !UnitAction.restart.isDestructive)
        #expect(UnitAction.restart.title == "Restart")
    }

    @Test func actionCommands() {
        #expect(Systemd.actionCommand(.restart, unit: "nginx.service", user: false, asRoot: false)
            == "LC_ALL=C sudo -n systemctl restart 'nginx.service' 2>&1; echo \"@@exit $?\"")
        #expect(Systemd.actionCommand(.stop, unit: "nginx.service", user: false, asRoot: true)
            == "systemctl stop 'nginx.service' 2>&1; echo \"@@exit $?\"")
        #expect(Systemd.actionCommand(.start, unit: "it's.service", user: true, asRoot: false)
            == "systemctl --user start 'it'\\''s.service' 2>&1; echo \"@@exit $?\"")
        #expect(Systemd.terminalCommand(.enable, unit: "nginx.service") == "sudo systemctl enable 'nginx.service'")
    }

    @Test func outcomes() {
        #expect(Systemd.outcome("@@exit 0\n") == .done)
        #expect(Systemd.outcome("sudo: a password is required\n@@exit 1\n") == .needsPassword)
        #expect(Systemd.outcome("sudo: a terminal is required to read the password\n@@exit 1\n") == .needsPassword)
        #expect(Systemd.outcome("Failed to restart x.service: Unit x.service not found.\n@@exit 5\n")
            == .failed("Failed to restart x.service: Unit x.service not found."))
    }
}
