import Core
import Foundation
@testable import PortainerCore

/// A scripted Portainer for model tests.
actor FakePortainer: PortainerServicing {
    var environmentList: [PortainerEnvironment] = []
    var containersByEnv: [Int: [DockerContainer]] = [:]
    var failingEnvs: Set<Int> = []
    var dockerNames: [Int: String] = [:]
    var actionError: APIError?
    var logReplies: [[LogLine]] = []
    var statsReplies: [StatsSample] = []
    var detailsByID: [String: ContainerDetails] = [:]
    private(set) var calls: [String] = []
    private(set) var logSinces: [String?] = []
    private(set) var logTails: [LogTail] = []
    var recreatedID = "new"

    func set(environments: [PortainerEnvironment]) { environmentList = environments }
    func set(containers: [DockerContainer], env: Int) { containersByEnv[env] = containers }
    func fail(env: Int) { failingEnvs.insert(env) }
    func set(dockerName: String, env: Int) { dockerNames[env] = dockerName }
    func failActions(_ error: APIError?) { actionError = error }
    func queueLogs(_ lines: [LogLine]) { logReplies.append(lines) }
    func queueStats(_ sample: StatsSample) { statsReplies.append(sample) }
    func set(details: ContainerDetails, id: String) { detailsByID[id] = details }
    func set(recreatedID: String) { self.recreatedID = recreatedID }
    func count(_ prefix: String) -> Int { calls.filter { $0.hasPrefix(prefix) }.count }

    func environments() async throws(APIError) -> [PortainerEnvironment] { environmentList }
    func dockerInfoName(env: Int) async throws(APIError) -> String? { dockerNames[env] }
    func containers(env: Int) async throws(APIError) -> [DockerContainer] {
        calls.append("containers \(env)")
        if failingEnvs.contains(env) { throw .timedOut }
        return containersByEnv[env] ?? []
    }
    func inspect(env: Int, id: String) async throws(APIError) -> ContainerDetails {
        calls.append("inspect \(id)")
        guard let details = detailsByID[id] else { throw .notFound }
        return details
    }
    func perform(_ action: ContainerAction, env: Int, id: String) async throws(APIError) {
        calls.append("\(action.rawValue) \(id)")
        if let actionError { throw actionError }
    }
    func recreate(env: Int, id: String, pullImage: Bool) async throws(APIError) -> String {
        calls.append("recreate \(id) pull=\(pullImage)")
        if let actionError { throw actionError }
        return recreatedID
    }
    func rename(env: Int, id: String, to name: String) async throws(APIError) {
        calls.append("rename \(id) \(name)")
        if let actionError { throw actionError }
    }
    func remove(env: Int, id: String, volumes: Bool) async throws(APIError) {
        calls.append("remove \(id) volumes=\(volumes)")
        if let actionError { throw actionError }
    }
    func logs(env: Int, id: String, tail: LogTail, since: String?) async throws(APIError) -> [LogLine] {
        logSinces.append(since)
        logTails.append(tail)
        return logReplies.isEmpty ? [] : logReplies.removeFirst()
    }
    func stats(env: Int, id: String) async throws(APIError) -> StatsSample {
        statsReplies.isEmpty ? StatsSample() : statsReplies.removeFirst()
    }
    func version() async throws(APIError) -> String { "2.27.3" }

    // Stacks
    var stacksByEnv: [Int: [PortainerStack]] = [:]
    var files: [Int: String] = [:]
    var stackError: APIError?
    var created: PortainerStack?

    func set(stacks: [PortainerStack], env: Int) { stacksByEnv[env] = stacks }
    func set(file: String, stack id: Int) { files[id] = file }
    func failStacks(_ error: APIError?) { stackError = error }

    /// While set, Start waits until `releaseStackStart()`, so a test can act while it runs.
    var holdingStart = false
    private var heldStart: CheckedContinuation<Void, Never>?
    func holdStackStart() { holdingStart = true }
    func releaseStackStart() {
        holdingStart = false
        heldStart?.resume()
        heldStart = nil
    }

    func stacks(env: Int) async throws(APIError) -> [PortainerStack] {
        calls.append("stacks \(env)")
        return stacksByEnv[env] ?? []
    }
    func stackFile(id: Int) async throws(APIError) -> String {
        calls.append("file \(id)")
        return files[id] ?? ""
    }
    func startStack(id: Int, env: Int) async throws(APIError) {
        calls.append("start stack \(id) env=\(env)")
        if holdingStart { await withCheckedContinuation { heldStart = $0 } }
        if let stackError { throw stackError }
    }
    func stopStack(id: Int, env: Int) async throws(APIError) {
        calls.append("stop stack \(id) env=\(env)")
        if let stackError { throw stackError }
    }
    func updateStack(id: Int, env: Int, file: String, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        calls.append("update stack \(id) env=\(env) file=\(file) vars=\(variables.map { "\($0.name)=\($0.value)" }.joined(separator: ",")) repull=\(options.repull) prune=\(options.prune)")
        if let stackError { throw stackError }
    }
    func gitRedeploy(id: Int, env: Int, git: StackGit, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        calls.append("git redeploy \(id) env=\(env) ref=\(git.reference) vars=\(variables.map { "\($0.name)=\($0.value)" }.joined(separator: ",")) repull=\(options.repull) prune=\(options.prune)")
        if let stackError { throw stackError }
    }
    func deleteStack(id: Int, env: Int) async throws(APIError) {
        calls.append("delete stack \(id) env=\(env)")
        if let stackError { throw stackError }
    }
    func createStack(env: Int, name: String, file: String, variables: [StackVariable]) async throws(APIError) -> PortainerStack {
        calls.append("create stack \(name) env=\(env)")
        if let stackError { throw stackError }
        return PortainerStack(id: 99, name: name, endpointID: env, variables: variables)
    }
    // Images, volumes and networks
    var imagesByEnv: [Int: [DockerImage]] = [:]
    var volumesByEnv: [Int: [DockerVolume]] = [:]
    var networksByEnv: [Int: [DockerNetwork]] = [:]
    var registryDigests: [String: String] = [:]
    /// The X-Registry-Auth sent with each digest question, by reference.
    var registryAuths: [String: String] = [:]
    var resourceError: APIError?
    var pruneResult = PruneResult(count: 0, reclaimed: 0)

    func set(images: [DockerImage], env: Int) { imagesByEnv[env] = images }
    func set(volumes: [DockerVolume], env: Int) { volumesByEnv[env] = volumes }
    func set(networks: [DockerNetwork], env: Int) { networksByEnv[env] = networks }
    func set(digest: String, for reference: String) { registryDigests[reference] = digest }
    func failResources(_ error: APIError?) { resourceError = error }
    func set(pruneResult: PruneResult) { self.pruneResult = pruneResult }

    func images(env: Int) async throws(APIError) -> [DockerImage] {
        calls.append("images \(env)")
        return imagesByEnv[env] ?? []
    }
    func pullImage(env: Int, reference: String) async throws(APIError) {
        calls.append("pull \(reference)")
        if let resourceError { throw resourceError }
    }
    func removeImage(env: Int, id: String) async throws(APIError) {
        calls.append("remove image \(id)")
        if let resourceError { throw resourceError }
    }
    var diskUsageByEnv: [Int: Int64] = [:]
    func set(imagesDiskUsage: Int64, env: Int) { diskUsageByEnv[env] = imagesDiskUsage }
    func imagesDiskUsage(env: Int) async throws(APIError) -> Int64 {
        calls.append("disk usage \(env)")
        guard let bytes = diskUsageByEnv[env] else { throw .notFound }
        return bytes
    }
    func pruneImages(env: Int) async throws(APIError) -> PruneResult {
        calls.append("prune images")
        if let resourceError { throw resourceError }
        return pruneResult
    }
    func volumes(env: Int) async throws(APIError) -> [DockerVolume] {
        calls.append("volumes \(env)")
        return volumesByEnv[env] ?? []
    }
    func removeVolume(env: Int, name: String) async throws(APIError) {
        calls.append("remove volume \(name)")
        if let resourceError { throw resourceError }
    }
    func pruneVolumes(env: Int) async throws(APIError) -> PruneResult {
        calls.append("prune volumes")
        if let resourceError { throw resourceError }
        return pruneResult
    }
    func networks(env: Int) async throws(APIError) -> [DockerNetwork] {
        calls.append("networks \(env)")
        return networksByEnv[env] ?? []
    }
    func removeNetwork(env: Int, id: String) async throws(APIError) {
        calls.append("remove network \(id)")
        if let resourceError { throw resourceError }
    }
    func openConsole(env: Int, id: String) async throws(APIError) -> ExecConsole {
        calls.append("console \(id)")
        return ExecConsole(exec: "exec-\(id)", url: URL(string: "wss://portainer.test/api/websocket/exec?id=exec-\(id)&endpointId=\(env)")!, apiKey: "k")
    }

    func resizeExec(env: Int, exec: String, cols: Int, rows: Int) async throws(APIError) {
        calls.append("resize \(exec) \(cols)x\(rows)")
    }

    func registryDigest(env: Int, reference: String, auth: String?) async throws(APIError) -> String {
        calls.append("digest \(reference)")
        if let auth { registryAuths[reference] = auth }
        guard let digest = registryDigests[reference] else { throw .notFound }
        return digest
    }
}

func waitUntil(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}
