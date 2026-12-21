import Core
import Foundation

/// Every Portainer call the screens need. Models depend on this, so tests can fake it.
public protocol PortainerServicing: Sendable {
    /// Docker standalone environments (Docker API and agent).
    func environments() async throws(APIError) -> [PortainerEnvironment]
    /// The Docker host's own name (`docker info`), for matching with Beszel.
    func dockerInfoName(env: Int) async throws(APIError) -> String?
    func containers(env: Int) async throws(APIError) -> [DockerContainer]
    func inspect(env: Int, id: String) async throws(APIError) -> ContainerDetails
    func perform(_ action: ContainerAction, env: Int, id: String) async throws(APIError)
    /// Recreates the container and returns the new container's id.
    func recreate(env: Int, id: String, pullImage: Bool) async throws(APIError) -> String
    func rename(env: Int, id: String, to name: String) async throws(APIError)
    func remove(env: Int, id: String, volumes: Bool) async throws(APIError)
    /// Log lines with Docker's timestamps; `since` is a timestamp from an earlier line.
    func logs(env: Int, id: String, tail: LogTail, since: String?) async throws(APIError) -> [LogLine]
    func stats(env: Int, id: String) async throws(APIError) -> StatsSample
    /// Portainer's version, for Test Connection.
    func version() async throws(APIError) -> String

    // Stacks
    /// This environment's stacks.
    func stacks(env: Int) async throws(APIError) -> [PortainerStack]
    func stackFile(id: Int) async throws(APIError) -> String
    func startStack(id: Int, env: Int) async throws(APIError)
    func stopStack(id: Int, env: Int) async throws(APIError)
    /// Deploys the stack again with this compose file and these variables (Update the Stack, Redeploy).
    func updateStack(id: Int, env: Int, file: String, variables: [StackVariable], options: StackDeployOptions) async throws(APIError)
    /// Pulls a Git stack's file again and deploys it.
    func gitRedeploy(id: Int, env: Int, git: StackGit, variables: [StackVariable], options: StackDeployOptions) async throws(APIError)
    func deleteStack(id: Int, env: Int) async throws(APIError)
    func createStack(env: Int, name: String, file: String, variables: [StackVariable]) async throws(APIError) -> PortainerStack
    // Images, volumes and networks
    func images(env: Int) async throws(APIError) -> [DockerImage]
    /// Pulls "name[:tag]"; fails when Docker reports an error inside its progress stream.
    func pullImage(env: Int, reference: String) async throws(APIError)
    func removeImage(env: Int, id: String) async throws(APIError)
    /// Removes every image no container uses.
    func pruneImages(env: Int) async throws(APIError) -> PruneResult
    /// Disk space all images take, counting shared layers once (`system/df`).
    func imagesDiskUsage(env: Int) async throws(APIError) -> Int64
    func volumes(env: Int) async throws(APIError) -> [DockerVolume]
    func removeVolume(env: Int, name: String) async throws(APIError)
    /// Removes every volume no container uses, named ones included.
    func pruneVolumes(env: Int) async throws(APIError) -> PruneResult
    func networks(env: Int) async throws(APIError) -> [DockerNetwork]
    func removeNetwork(env: Int, id: String) async throws(APIError)
    /// The registry's current digest for "name:tag", asked through the Docker host, signed in
    /// with `auth` (Docker's `X-Registry-Auth`) for a private registry.
    func registryDigest(env: Int, reference: String, auth: String?) async throws(APIError) -> String
    // Console
    /// Starts a shell in the container and says where its WebSocket is.
    func openConsole(env: Int, id: String) async throws(APIError) -> ExecConsole
    func resizeExec(env: Int, exec: String, cols: Int, rows: Int) async throws(APIError)
}

/// A shell started in a container: Portainer's WebSocket for it, and the token to open it with.
public struct ExecConsole: Hashable, Sendable {
    public let exec: String
    public let url: URL
    public let apiKey: String

    public init(exec: String, url: URL, apiKey: String) {
        self.exec = exec
        self.url = url
        self.apiKey = apiKey
    }
}

extension PortainerServicing {
    public func registryDigest(env: Int, reference: String) async throws(APIError) -> String {
        try await registryDigest(env: env, reference: reference, auth: nil)
    }
}

/// Talks to Portainer with an access token (`X-API-Key`), and to Docker through Portainer's
/// `api/endpoints/{id}/docker/…` pass-through.
public struct PortainerClient: PortainerServicing {
    let http: HTTPClient
    let connection: Connection

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    public func environments() async throws(APIError) -> [PortainerEnvironment] {
        try await http.send(Self.json(.get, "api/endpoints", query: [
            .init(name: "types", value: "1"), .init(name: "types", value: "2"), .init(name: "excludeSnapshots", value: "true"),
        ], as: [PortainerEnvironment].self), on: connection)
    }

    public func dockerInfoName(env: Int) async throws(APIError) -> String? {
        struct Info: Decodable { let Name: String? }
        let info = try await http.send(Self.json(.get, Self.docker(env, "info"), as: Info.self), on: connection)
        return info.Name.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func containers(env: Int) async throws(APIError) -> [DockerContainer] {
        try await http.send(Self.json(.get, Self.docker(env, "containers/json"), query: [.init(name: "all", value: "1")], as: [DockerContainer].self), on: connection)
    }

    public func inspect(env: Int, id: String) async throws(APIError) -> ContainerDetails {
        try await http.send(Self.json(.get, Self.docker(env, "containers/\(id)/json"), as: ContainerDetails.self), on: connection)
    }

    public func perform(_ action: ContainerAction, env: Int, id: String) async throws(APIError) {
        do throws(APIError) {
            _ = try await http.send(Endpoint.empty(.post, Self.docker(env, "containers/\(id)/\(action.path)")), on: connection)
        } catch {
            // Docker answers 304 when the container is already in that state.
            if case .server(status: 304, _) = error { return }
            throw error
        }
    }

    public func recreate(env: Int, id: String, pullImage: Bool) async throws(APIError) -> String {
        struct Body: Encodable, Sendable { let PullImage: Bool }
        struct Reply: Decodable, Sendable { let Id: String }
        return try await http.send(
            Self.json(.post, "api/docker/\(env)/containers/\(id)/recreate", body: Body(PullImage: pullImage), as: Reply.self),
            on: connection
        ).Id
    }

    /// An interactive shell in the container (bash when it has one), for the console.
    public func createExec(env: Int, id: String) async throws(APIError) -> String {
        struct Body: Encodable, Sendable {
            let AttachStdin = true, AttachStdout = true, AttachStderr = true, Tty = true
            let Cmd = ["/bin/sh", "-c", "command -v bash >/dev/null && exec bash || exec sh"]
        }
        struct Reply: Decodable, Sendable { let Id: String }
        return try await http.send(Self.json(.post, Self.docker(env, "containers/\(id)/exec"), body: Body(), as: Reply.self), on: connection).Id
    }

    /// Tells the console's shell its window size.
    public func resizeExec(env: Int, exec: String, cols: Int, rows: Int) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.post, Self.docker(env, "exec/\(exec)/resize"), query: [
            .init(name: "h", value: String(rows)), .init(name: "w", value: String(cols)),
        ]), on: connection)
    }

    /// Portainer's WebSocket for an exec: `ws` or `wss` like the server's address.
    public func execWebSocketURL(env: Int, exec: String) -> URL? {
        let url = connection.baseURL.appending(path: "api/websocket/exec")
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.queryItems = [.init(name: "id", value: exec), .init(name: "endpointId", value: String(env))]
        return components.url
    }

    public func openConsole(env: Int, id: String) async throws(APIError) -> ExecConsole {
        let exec = try await createExec(env: env, id: id)
        guard let url = execWebSocketURL(env: env, exec: exec) else { throw .invalidURL(connection.baseURL.absoluteString) }
        return ExecConsole(exec: exec, url: url, apiKey: connection.apiKey)
    }

    public func rename(env: Int, id: String, to name: String) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.post, Self.docker(env, "containers/\(id)/rename"), query: [.init(name: "name", value: name)]), on: connection)
    }

    public func remove(env: Int, id: String, volumes: Bool) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.delete, Self.docker(env, "containers/\(id)"), query: [
            .init(name: "v", value: volumes ? "1" : "0"), .init(name: "force", value: "1"),
        ]), on: connection)
    }

    public func logs(env: Int, id: String, tail: LogTail, since: String?) async throws(APIError) -> [LogLine] {
        var query: [URLQueryItem] = [
            .init(name: "stdout", value: "1"), .init(name: "stderr", value: "1"),
            .init(name: "timestamps", value: "1"), .init(name: "tail", value: tail.query),
        ]
        if let since, let seconds = DockerLogs.unixTime(since) { query.append(.init(name: "since", value: seconds)) }
        var endpoint = Endpoint<[LogLine]>(method: .get, path: Self.docker(env, "containers/\(id)/logs"), query: query) { data in
            DockerLogs.lines(from: data)
        }
        endpoint.timeout = 30
        return try await http.send(endpoint, on: connection)
    }

    public func stats(env: Int, id: String) async throws(APIError) -> StatsSample {
        try await http.send(
            Endpoint<StatsSample>(method: .get, path: Self.docker(env, "containers/\(id)/stats"), query: [.init(name: "stream", value: "false")]) { data in
                try StatsSample.decode(data)
            },
            on: connection
        )
    }

    public func version() async throws(APIError) -> String {
        struct Status: Decodable { let Version: String }
        return try await http.send(Self.json(.get, "api/system/status", as: Status.self), on: connection).Version
    }

    public func stacks(env: Int) async throws(APIError) -> [PortainerStack] {
        try await http.send(Self.json(.get, "api/stacks", query: [.init(name: "filters", value: "{\"EndpointID\":\(env)}")], as: [PortainerStack].self), on: connection)
            .filter { $0.endpointID == env }
    }

    public func stackFile(id: Int) async throws(APIError) -> String {
        struct Reply: Decodable { let StackFileContent: String }
        return try await http.send(Self.json(.get, "api/stacks/\(id)/file", as: Reply.self), on: connection).StackFileContent
    }

    public func startStack(id: Int, env: Int) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.post, "api/stacks/\(id)/start", query: Self.endpoint(env)), on: connection)
    }

    public func stopStack(id: Int, env: Int) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.post, "api/stacks/\(id)/stop", query: Self.endpoint(env)), on: connection)
    }

    public func updateStack(id: Int, env: Int, file: String, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        struct Body: Encodable, Sendable {
            let StackFileContent: String
            let Env: [StackVariable]
            let Prune: Bool
            let RepullImageAndRedeploy: Bool
            /// Portainer before 2.36 reads this one.
            let PullImage: Bool
        }
        let body = Body(StackFileContent: file, Env: variables, Prune: options.prune, RepullImageAndRedeploy: options.repull, PullImage: options.repull)
        var endpoint = Endpoint<EmptyResponse>.empty(.put, "api/stacks/\(id)", query: Self.endpoint(env), body: body)
        endpoint.timeout = 600
        _ = try await http.send(endpoint, on: connection)
    }

    public func gitRedeploy(id: Int, env: Int, git: StackGit, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        let reference = git.reference
        struct Body: Encodable, Sendable {
            let RepositoryReferenceName: String
            /// With the saved user name and an empty password, Portainer reuses its saved
            /// password; 2.27 drops the saved credentials otherwise.
            let RepositoryAuthentication: Bool
            let RepositoryUsername: String
            let RepositoryPassword: String
            let Env: [StackVariable]
            let Prune: Bool
            let RepullImageAndRedeploy: Bool
            let PullImage: Bool
        }
        let body = Body(RepositoryReferenceName: reference, RepositoryAuthentication: git.username != nil,
                        RepositoryUsername: git.username ?? "", RepositoryPassword: "", Env: variables, Prune: options.prune, RepullImageAndRedeploy: options.repull, PullImage: options.repull)
        var endpoint = Endpoint<EmptyResponse>.empty(.put, "api/stacks/\(id)/git/redeploy", query: Self.endpoint(env), body: body)
        endpoint.timeout = 600
        _ = try await http.send(endpoint, on: connection)
    }

    public func deleteStack(id: Int, env: Int) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.delete, "api/stacks/\(id)", query: Self.endpoint(env) + [.init(name: "external", value: "false")]), on: connection)
    }

    public func createStack(env: Int, name: String, file: String, variables: [StackVariable]) async throws(APIError) -> PortainerStack {
        struct Body: Encodable, Sendable {
            let Name: String
            let StackFileContent: String
            let Env: [StackVariable]
        }
        var endpoint = Self.json(.post, "api/stacks/create/standalone/string", query: Self.endpoint(env),
                                 body: Body(Name: name, StackFileContent: file, Env: variables), as: PortainerStack.self)
        endpoint.timeout = 600
        return try await http.send(endpoint, on: connection)
    }

    public func images(env: Int) async throws(APIError) -> [DockerImage] {
        try await http.send(Self.json(.get, Self.docker(env, "images/json"), as: [DockerImage].self), on: connection)
    }

    public func pullImage(env: Int, reference: String) async throws(APIError) {
        let (name, tag) = ImageReference.split(reference)
        // A pinned reference ("x@sha256:…") pulls that digest; Docker takes it in `tag`.
        let digest = reference.firstIndex(of: "@").map { String(reference[reference.index(after: $0)...]) }
        var endpoint = Endpoint<String?>(method: .post, path: Self.docker(env, "images/create"),
                                         query: [.init(name: "fromImage", value: name), .init(name: "tag", value: digest ?? (tag.isEmpty ? "latest" : tag))]) { data in
            DockerStream.error(in: data)
        }
        endpoint.timeout = 900
        if let message = try await http.send(endpoint, on: connection) {
            throw .server(status: 200, message: message)
        }
    }

    public func removeImage(env: Int, id: String) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.delete, Self.docker(env, "images/\(id)")), on: connection)
    }

    public func imagesDiskUsage(env: Int) async throws(APIError) -> Int64 {
        struct Reply: Decodable { let LayersSize: Int64? }
        var endpoint = Self.json(.get, Self.docker(env, "system/df"), query: [.init(name: "type", value: "image")], as: Reply.self)
        endpoint.timeout = 60
        return try await http.send(endpoint, on: connection).LayersSize ?? 0
    }

    public func pruneImages(env: Int) async throws(APIError) -> PruneResult {
        struct Reply: Decodable { let ImagesDeleted: [JSONValue]?; let SpaceReclaimed: Int64? }
        var endpoint = Self.json(.post, Self.docker(env, "images/prune"), query: [.init(name: "filters", value: "{\"dangling\":[\"false\"]}")], as: Reply.self)
        endpoint.timeout = 300
        let reply = try await http.send(endpoint, on: connection)
        return PruneResult(count: reply.ImagesDeleted?.count ?? 0, reclaimed: reply.SpaceReclaimed ?? 0)
    }

    public func volumes(env: Int) async throws(APIError) -> [DockerVolume] {
        struct Reply: Decodable { let Volumes: [DockerVolume]? }
        return try await http.send(Self.json(.get, Self.docker(env, "volumes"), as: Reply.self), on: connection).Volumes ?? []
    }

    public func removeVolume(env: Int, name: String) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.delete, Self.docker(env, "volumes/\(name)")), on: connection)
    }

    public func pruneVolumes(env: Int) async throws(APIError) -> PruneResult {
        struct Reply: Decodable { let VolumesDeleted: [String]?; let SpaceReclaimed: Int64? }
        var endpoint = Self.json(.post, Self.docker(env, "volumes/prune"), query: [.init(name: "filters", value: "{\"all\":[\"true\"]}")], as: Reply.self)
        endpoint.timeout = 300
        let reply = try await http.send(endpoint, on: connection)
        return PruneResult(count: reply.VolumesDeleted?.count ?? 0, reclaimed: reply.SpaceReclaimed ?? 0)
    }

    public func networks(env: Int) async throws(APIError) -> [DockerNetwork] {
        try await http.send(Self.json(.get, Self.docker(env, "networks"), as: [DockerNetwork].self), on: connection)
    }

    public func removeNetwork(env: Int, id: String) async throws(APIError) {
        _ = try await http.send(Endpoint.empty(.delete, Self.docker(env, "networks/\(id)")), on: connection)
    }

    public func registryDigest(env: Int, reference: String, auth: String?) async throws(APIError) -> String {
        struct Reply: Decodable {
            struct Descriptor: Decodable { let digest: String }
            let Descriptor: Descriptor
        }
        var endpoint = Self.json(.get, Self.docker(env, "distribution/\(reference)/json"), as: Reply.self)
        endpoint.timeout = 30
        // Portainer passes this header through unchanged for distribution calls.
        if let auth { endpoint.headers["X-Registry-Auth"] = auth }
        return try await http.send(endpoint, on: connection).Descriptor.digest
    }

    static func endpoint(_ env: Int) -> [URLQueryItem] { [.init(name: "endpointId", value: String(env))] }

    static func docker(_ env: Int, _ path: String) -> String { "api/endpoints/\(env)/docker/\(path)" }

    static func json<Item: Decodable & Sendable>(_ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [], body: (any Encodable & Sendable)? = nil, as type: Item.Type) -> Endpoint<Item> {
        Endpoint(method: method, path: path, query: query, body: body) { data in
            try JSONDecoder().decode(Item.self, from: data)
        }
    }
}
