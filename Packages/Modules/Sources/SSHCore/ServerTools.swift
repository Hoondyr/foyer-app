import Foundation

/// One process from `ps`, for the Processes tool.
public struct ProcessRow: Hashable, Sendable, Identifiable {
    public let pid: Int
    public let user: String
    /// Cumulative CPU time from `/proc/<pid>/stat`, in seconds (clock ticks / CLK_TCK).
    public var cpuSeconds: Double?
    /// top-style: 100 is one core. nil when the server's `ps` can't say (BusyBox).
    public var cpuPercent: Double?
    public let memoryPercent: Double?
    public let residentKB: Int
    public let command: String
    public var id: Int { pid }

    public init(pid: Int, user: String, cpuSeconds: Double?, cpuPercent: Double?, memoryPercent: Double?, residentKB: Int, command: String) {
        self.pid = pid
        self.user = user
        self.cpuSeconds = cpuSeconds
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.residentKB = residentKB
        self.command = command
    }

    /// The program's name: the command's first word without its path.
    public var name: String {
        let first = command.split(separator: " ").first.map(String.init) ?? command
        return first.split(separator: "/").last.map(String.init) ?? first
    }
}

public enum KillSignal: String, Sendable {
    case term = "TERM", kill = "KILL"
}

public enum KillOutcome: Equatable, Sendable {
    case done, notPermitted, gone, failed(String)
}

public enum Processes {
    /// procps `ps` (CPU and memory share), else BusyBox's (no CPU or memory columns); lines cut
    /// to 512 characters. Then each process's CPU ticks from `/proc`, for a top-style CPU.
    public static let command = "{ ps -eo pid=,user:32=,pcpu=,pmem=,rss=,args= 2>/dev/null || ps -o pid,user,rss,args; } | cut -c1-512; "
        + "echo \"@@hz $(getconf CLK_TCK 2>/dev/null || echo 100)\"; cat /proc/[0-9]*/stat 2>/dev/null; true"

    public enum Sort: String, CaseIterable, Sendable {
        case cpu, memory
    }

    public static func parse(_ output: String) -> [ProcessRow] {
        var rows: [ProcessRow] = []
        var hz: Double?
        var ticks: [Int: Double] = [:]
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@@hz ") {
                hz = Double(line.dropFirst(5)).flatMap { $0 > 0 ? $0 : nil } ?? 100
                continue
            }
            if let hz {
                // pid (comm) state ppid … utime stime: fields after the last ")" (comm may hold spaces).
                guard let close = line.lastIndex(of: ")"), let pid = Int(line.prefix { $0 != " " }) else { continue }
                let fields = line[line.index(after: close)...].split(separator: " ")
                guard fields.count > 12, let user = Double(fields[11]), let system = Double(fields[12]) else { continue }
                ticks[pid] = (user + system) / hz
                continue
            }
            if let row = procpsRow(line) ?? busyBoxRow(line) { rows.append(row) }
        }
        guard !ticks.isEmpty else { return rows }
        return rows.map { row in
            var copy = row
            copy.cpuSeconds = ticks[row.pid]
            return copy
        }
    }

    /// `pid user pcpu pmem rss args`.
    private static func procpsRow(_ line: String) -> ProcessRow? {
        let f = line.split(maxSplits: 5, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
        guard f.count == 6, let pid = Int(f[0]), let cpu = Double(f[2]), let memory = Double(f[3]), let rss = Int(f[4]) else { return nil }
        return ProcessRow(pid: pid, user: f[1], cpuSeconds: nil, cpuPercent: cpu, memoryPercent: memory, residentKB: rss, command: f[5])
    }

    /// BusyBox `pid user rss args`, rss like `900`, `10m` or `1.2g`; its header line doesn't parse.
    private static func busyBoxRow(_ line: String) -> ProcessRow? {
        let f = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
        guard f.count == 4, let pid = Int(f[0]), let rss = kilobytes(f[2]) else { return nil }
        return ProcessRow(pid: pid, user: f[1], cpuSeconds: nil, cpuPercent: nil, memoryPercent: nil, residentKB: rss, command: f[3])
    }

    private static func kilobytes(_ text: String) -> Int? {
        let scale: Double
        var number = text.lowercased()
        switch number.last {
        case "k": scale = 1; number.removeLast()
        case "m": scale = 1024; number.removeLast()
        case "g": scale = 1024 * 1024; number.removeLast()
        default: scale = 1
        }
        return Double(number).map { Int($0 * scale) }
    }

    public static func withLiveCPU(previous: [ProcessRow], current: [ProcessRow], elapsed: Double) -> [ProcessRow] {
        guard elapsed > 0 else { return current }
        let before = Dictionary(previous.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return current.map { row in
            guard let now = row.cpuSeconds, let then = before[row.pid]?.cpuSeconds else { return row }
            var copy = row
            copy.cpuPercent = max(0, 100 * (now - then) / elapsed)
            return copy
        }
    }

    public static func sorted(_ rows: [ProcessRow], by sort: Sort) -> [ProcessRow] {
        rows.sorted { a, b in
            let (x, y) = sort == .cpu ? (a.cpuPercent ?? -1, b.cpuPercent ?? -1) : (a.memoryPercent ?? -1, b.memoryPercent ?? -1)
            return x != y ? x > y : a.pid < b.pid
        }
    }

    public static func filtered(_ rows: [ProcessRow], search: String) -> [ProcessRow] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return rows }
        return rows.filter { $0.command.localizedCaseInsensitiveContains(text) || $0.user.localizedCaseInsensitiveContains(text) }
    }

    public static func killCommand(pid: Int, signal: KillSignal) -> String {
        "kill -\(signal.rawValue) \(pid) 2>&1; echo \"@@exit $?\""
    }

    /// For the terminal, when a plain kill wasn't permitted.
    public static func sudoKillCommand(pid: Int, signal: KillSignal) -> String {
        "sudo kill -\(signal.rawValue) \(pid)"
    }

    public static func killOutcome(_ output: String) -> KillOutcome {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.contains("@@exit 0") { return .done }
        if output.contains("Operation not permitted") { return .notPermitted }
        if output.contains("No such process") { return .gone }
        return .failed(lines.first { !$0.hasPrefix("@@exit") } ?? "")
    }
}

public enum PackageManager: String, Sendable {
    case apt, dnf, pacman
}

public struct PackageUpdate: Hashable, Sendable, Identifiable {
    public let name: String
    public let current: String?
    public let available: String
    public var id: String { name }

    public init(name: String, current: String?, available: String) {
        self.name = name
        self.current = current
        self.available = available
    }
}

public struct UpdateCheck: Equatable, Sendable {
    public var manager: PackageManager?
    public var updates: [PackageUpdate]
    public var restartRequired: Bool
    /// The check itself failed (a repository that can't be reached): what it printed.
    public var failure: String?

    public init(manager: PackageManager? = nil, updates: [PackageUpdate] = [], restartRequired: Bool = false, failure: String? = nil) {
        self.manager = manager
        self.updates = updates
        self.restartRequired = restartRequired
        self.failure = failure
    }
}

public enum SystemUpdates {
    /// Detects the package manager and lists pending updates without root. `@@status` is the
    /// list command's exit code: dnf exits 100 when there are updates, checkupdates 2 when there
    /// are none, and anything else means the check failed. The trailing `true` keeps the script
    /// itself from failing.
    public static let command = [
        "if command -v apt-get >/dev/null 2>&1; then echo '@@manager apt'; apt list --upgradable 2>/dev/null;",
        "elif command -v dnf >/dev/null 2>&1; then echo '@@manager dnf'; dnf -q check-update 2>&1; echo \"@@status $?\";",
        "if command -v needs-restarting >/dev/null 2>&1; then needs-restarting -r >/dev/null 2>&1; [ $? -eq 1 ] && echo '@@reboot'; fi;",
        "elif command -v pacman >/dev/null 2>&1; then echo '@@manager pacman';",
        "if command -v checkupdates >/dev/null 2>&1; then checkupdates 2>&1; echo \"@@status $?\"; else pacman -Qu 2>/dev/null; fi;",
        "fi; [ -f /var/run/reboot-required ] && echo '@@reboot'; true",
    ].joined(separator: " ")

    public static func parse(_ output: String) -> UpdateCheck {
        var check = UpdateCheck()
        var obsoleting = false
        var other: [String] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@@manager ") {
                check.manager = PackageManager(rawValue: String(line.dropFirst("@@manager ".count)))
                continue
            }
            if line == "@@reboot" { check.restartRequired = true; continue }
            if line.hasPrefix("@@status "), let status = Int(line.dropFirst("@@status ".count)) {
                let fine: Set<Int> = check.manager == .pacman ? [0, 2] : [0, 100]
                if !fine.contains(status) {
                    check.failure = other.isEmpty ? "The package check failed (exit \(status))." : other.joined(separator: "\n")
                    check.updates = []
                }
                continue
            }
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            var update: PackageUpdate?
            switch check.manager {
            case .apt:
                if let slash = fields.first?.firstIndex(of: "/"), fields.count >= 2 {
                    var current: String?
                    if let range = line.range(of: "[upgradable from: ") {
                        current = String(line[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "] "))
                    }
                    update = PackageUpdate(name: String(fields[0][..<slash]), current: current, available: fields[1])
                }
            case .dnf:
                if line.hasPrefix("Obsoleting") { obsoleting = true }
                if !obsoleting, fields.count >= 3, let dot = fields[0].lastIndex(of: ".") {
                    update = PackageUpdate(name: String(fields[0][..<dot]), current: nil, available: fields[1])
                }
            case .pacman:
                if fields.count >= 4, fields[2] == "->" {
                    update = PackageUpdate(name: fields[0], current: fields[1], available: fields[3])
                }
            case nil:
                break
            }
            if let update {
                // Multi-arch apt lists the same package once per architecture.
                if !check.updates.contains(where: { $0.name == update.name }) { check.updates.append(update) }
            } else if !line.isEmpty, !line.hasPrefix("Listing") {
                other.append(line)
            }
        }
        return check
    }

    /// `command` with `sudo` in front, unless the login is root (Proxmox, minimal Debian).
    public static func elevated(_ command: String, asRoot: Bool) -> String {
        asRoot ? command : "sudo " + command
    }

    /// Arch's kernel packages, left out of Upgrade All.
    static let pacmanKernels = ["linux", "linux-lts", "linux-zen", "linux-hardened", "linux-rt",
                                "linux-headers", "linux-lts-headers", "linux-zen-headers", "linux-hardened-headers", "linux-rt-headers"]

    /// Kernels are installed by hand only: Upgrade All leaves them out.
    public static func isKernel(_ name: String, manager: PackageManager) -> Bool {
        switch manager {
        case .apt:
            // Debian and Ubuntu kernels and their meta packages; Proxmox and Raspberry Pi kernels.
            let notKernels: Set<String> = ["linux-firmware", "linux-libc-dev", "linux-base", "linux-sound-base"]
            if name.hasPrefix("linux-") { return !notKernels.contains(name) }
            return ["pve-kernel", "proxmox-kernel", "proxmox-default-kernel", "raspberrypi-kernel"].contains { name.hasPrefix($0) }
        case .dnf:
            return name.hasPrefix("kernel")
        case .pacman:
            return pacmanKernels.contains(name)
        }
    }

    /// The updates Upgrade All installs: everything but kernels.
    public static func appUpdates(_ check: UpdateCheck) -> [PackageUpdate] {
        guard let manager = check.manager else { return [] }
        return check.updates.filter { !isKernel($0.name, manager: manager) }
    }

    /// Upgrades everything but the kernel. apt installs the listed packages (`apt-get upgrade`
    /// can't leave a package out); dnf and pacman upgrade all with the kernels excluded.
    public static func upgradeCommand(_ manager: PackageManager, packages: [String], asRoot: Bool) -> String {
        switch manager {
        case .apt:
            elevated("apt-get update", asRoot: asRoot) + " && "
                + elevated("apt-get install --only-upgrade " + packages.map(InstallCommand.quoted).joined(separator: " "), asRoot: asRoot)
        case .dnf: elevated("dnf upgrade --exclude='kernel*'", asRoot: asRoot)
        case .pacman: elevated("pacman -Syu --ignore " + pacmanKernels.joined(separator: ","), asRoot: asRoot)
        }
    }

    /// The tmux session an upgrade runs in.
    public static let tmuxSession = "foyer-upgrade"

    /// The line typed into the terminal for an upgrade: inside tmux when the server has it (and
    /// the shell isn't in tmux already), so the upgrade keeps going when iOS closes the terminal
    /// in the background; it waits for Return at the end so the result stays readable. A session
    /// already running is attached instead of starting a second upgrade. Run by `sh`, so it works
    /// from fish too.
    /// The finished line says whether the upgrade failed, with its exit code.
    public static func terminalLine(_ command: String) -> String {
        let report = "s=$?; echo; if [ $s -eq 0 ]; then printf '%s. Press Return to close. ' Finished; "
            + "else printf 'Failed (exit %s). Press Return to close. ' $s; fi"
        let finished = command + "; " + report + "; read _"
        let tmux = "tmux new-session -A -s " + tmuxSession + " " + POSIXShell.quoted(POSIXShell.command(finished))
        return POSIXShell.command("if [ -z \"$TMUX\" ] && command -v tmux >/dev/null 2>&1; then exec " + tmux + "; else " + command + "; " + report + "; fi")
    }
}

public enum Power: Sendable {
    case reboot, shutDown

    /// `reboot` and `poweroff` work on systemd and on OpenRC (Alpine).
    public func command(asRoot: Bool) -> String {
        SystemUpdates.elevated(self == .reboot ? "reboot" : "poweroff", asRoot: asRoot)
    }
}
