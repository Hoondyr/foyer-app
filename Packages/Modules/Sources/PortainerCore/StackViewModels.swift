import Core
import Foundation
import Observation

/// A row of the Stacks list: a stack Portainer manages, or a Compose project it only sees
/// through its containers ("Limited", view only, as in Portainer's web UI).
public struct StackRow: Identifiable, Hashable, Sendable {
    public let name: String
    public let stack: PortainerStack?
    public let containers: [DockerContainer]

    public var id: String { name }
    public var running: Int { containers.filter { $0.state == .running }.count }
    public var isLimited: Bool { stack == nil }

    public init(name: String, stack: PortainerStack?, containers: [DockerContainer]) {
        self.name = name
        self.stack = stack
        self.containers = containers
    }
}

public enum StackList {
    /// This environment's stacks and the Compose projects on its containers, by name.
    public static func rows(stacks: [PortainerStack], containers: [DockerContainer], env: Int) -> [StackRow] {
        let own = stacks.filter { $0.endpointID == env }
        let byProject = Dictionary(grouping: containers.filter { $0.stack != nil }, by: { $0.stack ?? "" })
        var names = Set(own.map(\.name))
        names.formUnion(byProject.keys)
        return names
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { name in
                StackRow(
                    name: name,
                    stack: own.first { $0.name == name },
                    containers: (byProject[name] ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                )
            }
    }
}

/// The rule Docker Compose has for project names, checked before Portainer is asked.
public enum StackName {
    public static func problem(_ name: String) -> String? {
        guard !name.isEmpty else { return "Enter a name." }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard name.allSatisfy({ allowed.contains($0) }) else { return "Use lowercase letters, numbers, - and _ only." }
        guard let first = name.first, first.isLetter || first.isNumber else { return "Start with a letter or number." }
        return nil
    }
}

/// One environment's stacks, searched.
@MainActor
@Observable
public final class StacksModel {
    public private(set) var state: Loadable<[StackRow]> = .idle
    public var search = ""

    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing) {
        self.env = env
        self.client = client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let stacks = try await client.stacks(env: env)
            let containers = try await client.containers(env: env)
            state = .loaded(StackList.rows(stacks: stacks, containers: containers, env: env))
        } catch {
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public var visibleRows: [StackRow] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        let rows = state.value ?? []
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }
}

/// One stack: its settings, compose file, containers and actions.
@MainActor
@Observable
public final class StackModel {
    public private(set) var stacks: Loadable<[PortainerStack]> = .idle
    public private(set) var file: String?
    /// A stack action (Start, Stop, Redeploy, Delete) is running.
    public private(set) var isWorking = false
    /// The stack's containers, with the same actions as the Containers list.
    public let containers: ContainersModel

    public let env: Int
    public let name: String
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, name: String, client: any PortainerServicing) {
        self.env = env
        self.name = name
        self.client = client
        containers = ContainersModel(env: env, client: client)
    }

    public var row: StackRow? {
        StackList.rows(stacks: stacks.value ?? [], containers: containers.containers.value ?? [], env: env).first { $0.name == name }
    }

    public var stack: PortainerStack? { row?.stack }

    public func load() async {
        let previous = stacks.value
        stacks = .loading(previous: previous)
        do throws(APIError) {
            stacks = .loaded(try await client.stacks(env: env))
        } catch {
            stacks = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
        await containers.load()
        if let stack, !stack.isGit, let text = try? await client.stackFile(id: stack.id) { file = text }
    }

    public func start() async throws(APIError) {
        guard let stack else { return }
        try await exclusive { () async throws(APIError) in try await client.startStack(id: stack.id, env: env) }
    }

    public func stop() async throws(APIError) {
        guard let stack else { return }
        try await exclusive { () async throws(APIError) in try await client.stopStack(id: stack.id, env: env) }
    }

    /// Deploys the stack again with the file and variables Portainer has now. Refused when the
    /// variables couldn't be read, since sending none would wipe them.
    public func redeploy(options: StackDeployOptions) async throws(APIError) {
        guard let stack else { return }
        try await exclusive { () async throws(APIError) in
            let current = try await client.deployableStack(id: stack.id, env: env)
            let text = try await client.stackFile(id: current.id)
            try await client.updateStack(id: current.id, env: env, file: text, variables: current.variables, options: options)
        }
    }

    /// An editor on the file and variables Portainer has now. Nil while another action runs.
    public func editor() async throws(APIError) -> StackEditorModel? {
        guard let stack, !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        let current = try await client.deployableStack(id: stack.id, env: env)
        return StackEditorModel(env: env, client: client, stack: current, file: try await client.stackFile(id: current.id))
    }

    /// Pulls a Git stack's file from its own branch and deploys it.
    public func pullAndRedeploy(options: StackDeployOptions) async throws(APIError) {
        guard let stack, stack.isGit else { return }
        try await exclusive { () async throws(APIError) in
            let current = try await client.deployableStack(id: stack.id, env: env)
            guard let git = current.git else { throw APIError.notFound }
            try await client.gitRedeploy(id: current.id, env: env, git: git, variables: current.variables, options: options)
        }
    }

    /// Deletes the stack; true when it's gone.
    @discardableResult
    public func delete() async throws(APIError) -> Bool {
        guard let stack, !isWorking else { return false }
        try await exclusive { () async throws(APIError) in try await client.deleteStack(id: stack.id, env: env) }
        return true
    }

    /// One stack action at a time: a second one while the first runs (a double tap, Start
    /// then Redeploy) is ignored, and the screen's buttons are off meanwhile.
    private func exclusive(_ work: () async throws(APIError) -> Void) async throws(APIError) {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        try await reloading(work)
    }

    /// Every action reloads afterwards, even when it failed, so nothing is left stale.
    private func reloading(_ work: () async throws(APIError) -> Void) async throws(APIError) {
        do throws(APIError) {
            try await work()
        } catch {
            await load()
            throw error
        }
        await load()
    }
}

/// The compose editor's draft: a new stack (with a name) or an edit of an existing one.
@MainActor
@Observable
public final class StackEditorModel {
    public var name = ""
    public var file: String
    public var variables: [StackVariable]

    public let env: Int
    /// nil when creating a stack.
    public let stack: PortainerStack?
    @ObservationIgnored private var savedFile: String
    @ObservationIgnored private var savedVariables: [StackVariable]
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing, stack: PortainerStack?, file: String) {
        self.env = env
        self.client = client
        self.stack = stack
        self.file = file
        variables = stack?.variables ?? []
        savedFile = file
        savedVariables = stack?.variables ?? []
    }

    public var isCreating: Bool { stack == nil }

    public var isDirty: Bool {
        file != savedFile || variables != savedVariables || (isCreating && !name.isEmpty)
    }

    public var nameProblem: String? { isCreating ? StackName.problem(name) : nil }

    public var variablesProblem: String? {
        if stack?.variablesUnreadable == true { return "Portainer sent variables Foyer can't read. Edit this stack in Portainer." }
        if variables.contains(where: { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }) { return "Each variable needs a name." }
        if Set(variables.map(\.name)).count != variables.count { return "Variable names must be different." }
        return nil
    }

    public var fileProblem: String? {
        file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter the compose file." : nil
    }

    public var canSave: Bool { nameProblem == nil && variablesProblem == nil && fileProblem == nil }

    /// Where the deploy options start: no re-pull, and the stack's own prune setting.
    public var defaultOptions: StackDeployOptions { StackDeployOptions(repull: false, prune: stack?.prune ?? false) }

    /// Updates the stack; the draft stays as it is when Portainer refuses.
    public func save(options: StackDeployOptions) async throws(APIError) {
        guard let stack else { return }
        try await client.updateStack(id: stack.id, env: env, file: file, variables: variables, options: options)
        savedFile = file
        savedVariables = variables
    }

    /// Whether the file or variables were changed in Portainer since the editor opened, so
    /// saving would undo that.
    public func changedInPortainer() async throws(APIError) -> Bool {
        guard let stack else { return false }
        let current = try await client.deployableStack(id: stack.id, env: env)
        if current.variables != savedVariables { return true }
        return try await client.stackFile(id: stack.id) != savedFile
    }

    public func create() async throws(APIError) -> PortainerStack {
        let created = try await client.createStack(env: env, name: name, file: file, variables: variables)
        savedFile = file
        savedVariables = variables
        name = ""
        return created
    }
}

private extension PortainerServicing {
    /// The stack as Portainer has it now, or an error when it's gone or its variables can't be
    /// read (sending the stack back would lose them).
    func deployableStack(id: Int, env: Int) async throws(APIError) -> PortainerStack {
        guard let stack = try await stacks(env: env).first(where: { $0.id == id }) else { throw .notFound }
        guard !stack.variablesUnreadable else { throw .decoding("The stack's variables couldn't be read") }
        return stack
    }
}
