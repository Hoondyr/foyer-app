import Foundation

/// The kinds of unit the Systemd screen lists.
public enum UnitKind: String, CaseIterable, Sendable {
    case service, timer, socket
}

public struct SystemdUnit: Identifiable, Hashable, Sendable {
    public let name: String
    public let kind: UnitKind?
    public let load: String
    public let active: String
    public let sub: String
    public let description: String
    /// enabled, disabled, static, masked … from list-unit-files.
    public let fileState: String?
    public var id: String { name }

    public init(name: String, load: String, active: String, sub: String, description: String, fileState: String?) {
        self.name = name
        kind = name.split(separator: ".").last.flatMap { UnitKind(rawValue: String($0)) }
        self.load = load
        self.active = active
        self.sub = sub
        self.description = description
        self.fileState = fileState
    }

    public var isMasked: Bool { load == "masked" || fileState == "masked" }
    public var isFailed: Bool { active == "failed" && !isMasked }
    public var isActive: Bool { active == "active" && !isMasked }
    public var isInactive: Bool { !isActive && !isFailed && !isMasked }
}

public struct SystemdList: Hashable, Sendable {
    public let units: [SystemdUnit]
    /// systemctl couldn't list units (not booted with systemd, no user bus): what it said.
    public var problem: String?
}

public struct SystemdCounts: Hashable, Sendable {
    public let active: Int
    public let failed: Int
    public let inactive: Int
    public let masked: Int

    public init(_ units: [SystemdUnit]) {
        active = units.filter(\.isActive).count
        failed = units.filter(\.isFailed).count
        inactive = units.filter(\.isInactive).count
        masked = units.filter(\.isMasked).count
    }
}

public enum UnitStateFilter: String, CaseIterable, Sendable {
    case active, failed, inactive, masked
}

/// One unit's details, from `systemctl show`.
public struct UnitDetails: Hashable, Sendable {
    public let id: String
    public let description: String
    public let load: String
    public let active: String
    public let sub: String
    public let fileState: String
    public let pid: Int?
    public let memory: Int64?
    public let started: String?
    public let path: String?
    public let dropIns: [String]

    public var kind: UnitKind? { id.split(separator: ".").last.flatMap { UnitKind(rawValue: String($0)) } }
    public var isActive: Bool { active == "active" || active == "reloading" || active == "activating" }
    public var isMasked: Bool { load == "masked" || fileState == "masked" }
}

public enum UnitAction: String, CaseIterable, Sendable {
    case start, stop, restart, reload, enable, disable, mask, unmask

    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Asks first.
    public var isDestructive: Bool { self == .stop || self == .disable || self == .mask }
}

public enum ActionOutcome: Hashable, Sendable {
    case done
    /// `sudo -n` refused: the server wants a password, so the action goes to a terminal.
    case needsPassword
    case failed(String)
}

public enum Systemd {
    static let types = "--type=service,timer,socket"

    public static func listCommand(user: Bool) -> String {
        let ctl = user ? "systemctl --user" : "systemctl"
        return "command -v systemctl >/dev/null 2>&1 || echo @@none; "
            + "echo @@units; \(ctl) list-units --all --plain --no-legend --no-pager \(types) 2>&1; echo \"@@status $?\"; "
            + "echo @@files; \(ctl) list-unit-files --plain --no-legend --no-pager \(types) 2>/dev/null; true"
    }

    /// Nil when the server has no systemctl.
    public static func parse(_ output: String) -> SystemdList? {
        let lines = output.split(separator: "\n").map(String.init)
        if lines.contains("@@none") { return nil }
        var section = ""
        var raw: [(name: String, load: String, active: String, sub: String, description: String)] = []
        var files: [String: String] = [:]
        var status = 0
        var said: [String] = []
        for line in lines {
            if line.hasPrefix("@@status ") {
                status = Int(line.dropFirst(9)) ?? 0
                continue
            }
            if line.hasPrefix("@@") {
                section = line
                continue
            }
            var fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if fields.first == "●" || fields.first == "*" { fields.removeFirst() }
            switch section {
            case "@@units":
                guard fields.count >= 4, fields[0].contains(".") else {
                    said.append(line.trimmingCharacters(in: .whitespaces))
                    continue
                }
                raw.append((fields[0], fields[1], fields[2], fields[3], fields.dropFirst(4).joined(separator: " ")))
            case "@@files":
                guard fields.count >= 2, fields[0].contains(".") else { continue }
                files[fields[0]] = fields[1]
            default:
                continue
            }
        }
        var units = raw.map { SystemdUnit(name: $0.name, load: $0.load, active: $0.active, sub: $0.sub, description: $0.description, fileState: files[$0.name]) }
        let listed = Set(units.map(\.name))
        // Masked and disabled unit files that list-units leaves out. Templates (`foo@.service`)
        // can't be started themselves, so they stay out.
        for (name, state) in files.sorted(by: { $0.key < $1.key }) where !listed.contains(name) && !name.contains("@.") {
            guard state == "masked" || state == "disabled" else { continue }
            units.append(SystemdUnit(name: name, load: state == "masked" ? "masked" : "not-loaded", active: "inactive",
                                     sub: "dead", description: "", fileState: state))
        }
        var list = SystemdList(units: units)
        if status != 0, raw.isEmpty {
            list.problem = said.filter { !$0.isEmpty }.joined(separator: " ")
        }
        return list
    }

    public static func filtered(_ units: [SystemdUnit], kind: UnitKind?, state: UnitStateFilter?, search: String) -> [SystemdUnit] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return units.filter { unit in
            if let kind, unit.kind != kind { return false }
            switch state {
            case .active?: if !unit.isActive { return false }
            case .failed?: if !unit.isFailed { return false }
            case .inactive?: if !unit.isInactive { return false }
            case .masked?: if !unit.isMasked { return false }
            case nil: break
            }
            return query.isEmpty || unit.name.lowercased().contains(query) || unit.description.lowercased().contains(query)
        }
    }

    public static func showCommand(unit: String, user: Bool) -> String {
        "\(user ? "systemctl --user" : "systemctl") show \(InstallCommand.quoted(unit)) --no-pager "
            + "-p Id,Description,LoadState,ActiveState,SubState,UnitFileState,MainPID,MemoryCurrent,ActiveEnterTimestamp,FragmentPath,DropInPaths 2>/dev/null; true"
    }

    public static func parseShow(_ output: String) -> UnitDetails? {
        var values: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            values[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        guard let id = values["Id"], !id.isEmpty else { return nil }
        let pid = values["MainPID"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        let memory = values["MemoryCurrent"].flatMap { UInt64($0) }.flatMap { $0 < UInt64(Int64.max) ? Int64($0) : nil }
        let started = values["ActiveEnterTimestamp"].flatMap { $0.isEmpty || $0 == "n/a" ? nil : $0 }
        let path = values["FragmentPath"].flatMap { $0.isEmpty ? nil : $0 }
        let dropIns = (values["DropInPaths"] ?? "").split(separator: " ").map(String.init)
        return UnitDetails(id: id, description: values["Description"] ?? "", load: values["LoadState"] ?? "",
                           active: values["ActiveState"] ?? "", sub: values["SubState"] ?? "", fileState: values["UnitFileState"] ?? "",
                           pid: pid, memory: memory, started: started, path: path, dropIns: dropIns)
    }

    public static func catCommand(unit: String, user: Bool) -> String {
        "\(user ? "systemctl --user" : "systemctl") cat \(InstallCommand.quoted(unit)) --no-pager 2>&1; true"
    }

    /// What can be done now, the most likely first.
    public static func actions(for details: UnitDetails) -> [UnitAction] {
        if details.isMasked { return [.unmask] }
        var actions: [UnitAction] = []
        if details.isActive {
            actions.append(.restart)
            if details.kind == .service { actions.append(.reload) }
            actions.append(.stop)
        } else {
            actions.append(.start)
        }
        switch details.fileState {
        case "enabled", "enabled-runtime": actions.append(.disable)
        case "disabled": actions.append(.enable)
        default: break
        }
        actions.append(.mask)
        return actions
    }

    public static func actionCommand(_ action: UnitAction, unit: String, user: Bool, asRoot: Bool) -> String {
        // LC_ALL=C so sudo's "a password is required" isn't translated.
        let ctl = user ? "systemctl --user" : (asRoot ? "systemctl" : "LC_ALL=C sudo -n systemctl")
        return "\(ctl) \(action.rawValue) \(InstallCommand.quoted(unit)) 2>&1; echo \"@@exit $?\""
    }

    /// The same action in a terminal, where `sudo` can ask for the password.
    public static func terminalCommand(_ action: UnitAction, unit: String) -> String {
        "sudo systemctl \(action.rawValue) \(InstallCommand.quoted(unit))"
    }

    public static func outcome(_ output: String) -> ActionOutcome {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        if lines.last == "@@exit 0" { return .done }
        let text = lines.filter { !$0.hasPrefix("@@exit") }.joined(separator: " ")
        let lower = text.lowercased()
        if lower.contains("a password is required") || lower.contains("a terminal is required") || lower.contains("no tty present") {
            return .needsPassword
        }
        return .failed(text)
    }
}
