import Core
import Foundation
import Testing
@testable import PortainerCore

private func container(_ name: String, stack: String?, state: ContainerState = .running) -> DockerContainer {
    DockerContainer(id: name, name: name, image: "img/\(name)", state: state, stack: stack)
}

@Suite struct StackListTests {
    @Test func projectsPortainerDidNotStartAreLimited() {
        let rows = StackList.rows(
            stacks: [PortainerStack(id: 2, name: "media", endpointID: 3)],
            containers: [container("sonarr", stack: "media"), container("grafana", stack: "monitoring"), container("loose", stack: nil)],
            env: 3
        )
        #expect(rows.map(\.name) == ["media", "monitoring"])
        #expect(!rows[0].isLimited)
        #expect(rows[1].isLimited)
        #expect(rows[1].containers.map(\.name) == ["grafana"])
    }

    @Test func otherEnvironmentsAreIgnored() {
        let rows = StackList.rows(
            stacks: [PortainerStack(id: 2, name: "media", endpointID: 3), PortainerStack(id: 8, name: "lab", endpointID: 4)],
            containers: [], env: 3
        )
        #expect(rows.map(\.name) == ["media"])
    }

    @Test func stacksWithoutContainersAreListed() {
        let rows = StackList.rows(stacks: [PortainerStack(id: 2, name: "media", endpointID: 3, status: .inactive)], containers: [], env: 3)
        #expect(rows.count == 1)
        #expect(rows[0].containers.isEmpty)
        #expect(rows[0].stack?.status == .inactive)
    }

    @Test func runningCountsOnlyRunningContainers() {
        let rows = StackList.rows(
            stacks: [PortainerStack(id: 2, name: "media", endpointID: 3)],
            containers: [container("a", stack: "media"), container("b", stack: "media", state: .exited), container("c", stack: "media", state: .paused)],
            env: 3
        )
        #expect(rows[0].running == 1)
        #expect(rows[0].containers.count == 3)
    }

    @Test func sortedByNameIgnoringCase() {
        let rows = StackList.rows(
            stacks: [PortainerStack(id: 1, name: "zeta", endpointID: 3), PortainerStack(id: 2, name: "Alpha", endpointID: 3)],
            containers: [container("x", stack: "beta")], env: 3
        )
        #expect(rows.map(\.name) == ["Alpha", "beta", "zeta"])
    }
}

@MainActor
@Suite struct StacksModelTests {
    @Test func searchMatchesNames() async {
        let fake = FakePortainer()
        await fake.set(stacks: [PortainerStack(id: 1, name: "media", endpointID: 3), PortainerStack(id: 2, name: "tools", endpointID: 3)], env: 3)
        let model = StacksModel(env: 3, client: fake)
        await model.load()
        #expect(model.visibleRows.map(\.name) == ["media", "tools"])
        model.search = "MED"
        #expect(model.visibleRows.map(\.name) == ["media"])
    }
}

@MainActor
@Suite struct StackModelTests {
    let media = PortainerStack(id: 2, name: "media", endpointID: 3, variables: [StackVariable(name: "TZ", value: "UTC")], prune: true)
    let tools = PortainerStack(id: 5, name: "tools", endpointID: 3,
                               git: StackGit(url: "https://github.com/me/tools.git", reference: "refs/heads/main", path: "docker-compose.yml"))

    func fake() async -> FakePortainer {
        let fake = FakePortainer()
        await fake.set(stacks: [media, tools], env: 3)
        await fake.set(file: "services: {}\n", stack: 2)
        await fake.set(containers: [container("sonarr", stack: "media")], env: 3)
        return fake
    }

    @Test func redeploySendsCurrentFileAndVariables() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        #expect(model.file == "services: {}\n")
        #expect(model.row?.containers.map(\.name) == ["sonarr"])
        try await model.redeploy(options: StackDeployOptions(repull: true, prune: true))
        #expect(await fake.calls.contains("update stack 2 env=3 file=services: {}\n vars=TZ=UTC repull=true prune=true"))
    }

    /// Edited in Portainer after the screen loaded: the newer file and variables are deployed.
    @Test func redeploySendsWhatPortainerHasNow() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await fake.set(file: "newer\n", stack: 2)
        await fake.set(stacks: [PortainerStack(id: 2, name: "media", endpointID: 3, variables: [StackVariable(name: "TZ", value: "CET")])], env: 3)
        try await model.redeploy(options: StackDeployOptions(repull: false, prune: false))
        #expect(await fake.calls.contains("update stack 2 env=3 file=newer\n vars=TZ=CET repull=false prune=false"))
    }

    @Test func pullAndRedeploySendsVariablesPortainerHasNow() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "tools", client: fake)
        await model.load()
        let git = StackGit(url: "https://github.com/me/tools.git", reference: "refs/heads/next", path: "docker-compose.yml")
        await fake.set(stacks: [PortainerStack(id: 5, name: "tools", endpointID: 3, variables: [StackVariable(name: "A", value: "1")], git: git)], env: 3)
        try await model.pullAndRedeploy(options: StackDeployOptions(repull: false, prune: false))
        #expect(await fake.calls.contains("git redeploy 5 env=3 ref=refs/heads/next vars=A=1 repull=false prune=false"))
    }

    @Test func redeployStopsWhenVariablesBecameUnreadable() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await fake.set(stacks: [PortainerStack(id: 2, name: "media", endpointID: 3, variablesUnreadable: true)], env: 3)
        await #expect(throws: APIError.self) { try await model.redeploy(options: StackDeployOptions(repull: false, prune: false)) }
        #expect(!(await fake.calls.contains { $0.hasPrefix("update stack") }))
    }

    @Test func redeployStopsWhenTheStackIsGone() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await fake.set(stacks: [], env: 3)
        await #expect(throws: APIError.notFound) { try await model.redeploy(options: StackDeployOptions(repull: false, prune: false)) }
        #expect(!(await fake.calls.contains { $0.hasPrefix("update stack") }))
    }

    @Test func editorOpensOnWhatPortainerHasNow() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await fake.set(file: "newer\n", stack: 2)
        let editor = try #require(try await model.editor())
        #expect(editor.file == "newer\n")
        #expect(!editor.isDirty)
        #expect(!model.isWorking)
    }

    @Test func pullAndRedeployUsesGitReference() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "tools", client: fake)
        await model.load()
        #expect(model.file == nil)
        try await model.pullAndRedeploy(options: StackDeployOptions(repull: false, prune: false))
        #expect(await fake.calls.contains("git redeploy 5 env=3 ref=refs/heads/main vars= repull=false prune=false"))
    }

    @Test func actionsReloadEvenAfterFailure() async {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        let before = await fake.count("stacks")
        await fake.failStacks(.server(status: 500, message: nil))
        await #expect(throws: APIError.self) { try await model.stop() }
        #expect(await fake.count("stacks") == before + 1)
        #expect(await fake.calls.contains("stop stack 2 env=3"))
    }

    @Test func secondActionWhileOneRunsIsIgnored() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await fake.holdStackStart()
        let first = Task { try await model.start() }
        #expect(await waitUntil { await fake.calls.contains("start stack 2 env=3") })
        #expect(model.isWorking)
        try await model.redeploy(options: StackDeployOptions(repull: false, prune: false))
        #expect(try await model.delete() == false)
        await fake.releaseStackStart()
        try await first.value
        #expect(!model.isWorking)
        #expect(!(await fake.calls.contains { $0.hasPrefix("update stack") || $0.hasPrefix("delete stack") }))
    }

    @Test func unreadableVariablesBlockRedeployAndEdit() async throws {
        let broken = PortainerStack(id: 2, name: "media", endpointID: 3, variablesUnreadable: true)
        let fake = FakePortainer()
        await fake.set(stacks: [broken], env: 3)
        await fake.set(file: "services: {}\n", stack: 2)
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        await #expect(throws: APIError.self) { try await model.redeploy(options: StackDeployOptions(repull: false, prune: false)) }
        #expect(!(await fake.calls.contains { $0.hasPrefix("update stack") }))
        let editor = StackEditorModel(env: 3, client: fake, stack: broken, file: "services: {}\n")
        #expect(!editor.canSave)
    }

    @Test func deleteReturnsTrueAndSendsEndpoint() async throws {
        let fake = await fake()
        let model = StackModel(env: 3, name: "media", client: fake)
        await model.load()
        #expect(try await model.delete())
        #expect(await fake.calls.contains("delete stack 2 env=3"))
    }
}

@MainActor
@Suite struct StackEditorModelTests {
    let media = PortainerStack(id: 2, name: "media", endpointID: 3,
                               variables: [StackVariable(name: "TZ", value: "UTC"), StackVariable(name: "PUID", value: "1000")], prune: true)

    @Test func stackNamesFollowDockerRules() {
        let model = StackEditorModel(env: 3, client: FakePortainer(), stack: nil, file: "")
        #expect(model.nameProblem == "Enter a name.")
        model.name = "media"
        #expect(model.nameProblem == nil)
        model.name = "media_2-x"
        #expect(model.nameProblem == nil)
        model.name = "Media"
        #expect(model.nameProblem == "Use lowercase letters, numbers, - and _ only.")
        model.name = "my stack"
        #expect(model.nameProblem == "Use lowercase letters, numbers, - and _ only.")
        model.name = "-x"
        #expect(model.nameProblem == "Start with a letter or number.")
        let editing = StackEditorModel(env: 3, client: FakePortainer(), stack: media, file: "x")
        #expect(editing.nameProblem == nil)
    }

    @Test func variablesNeedUniqueNames() {
        let model = StackEditorModel(env: 3, client: FakePortainer(), stack: media, file: "x")
        #expect(model.variablesProblem == nil)
        model.variables.append(StackVariable(name: "", value: "1"))
        #expect(model.variablesProblem == "Each variable needs a name.")
        model.variables[2].name = "TZ"
        #expect(model.variablesProblem == "Variable names must be different.")
    }

    @Test func dirtyOnlyAfterAChange() {
        let model = StackEditorModel(env: 3, client: FakePortainer(), stack: media, file: "services: {}\n")
        #expect(!model.isDirty)
        model.file += "# note\n"
        #expect(model.isDirty)
        model.file = "services: {}\n"
        #expect(!model.isDirty)
        model.variables[0].value = "Europe/Amsterdam"
        #expect(model.isDirty)
        let creating = StackEditorModel(env: 3, client: FakePortainer(), stack: nil, file: "")
        #expect(!creating.isDirty)
        creating.name = "n"
        #expect(creating.isDirty)
    }

    @Test func failedSaveKeepsTheDraft() async {
        let fake = FakePortainer()
        await fake.failStacks(.server(status: 400, message: "bad compose"))
        let model = StackEditorModel(env: 3, client: fake, stack: media, file: "services: {}\n")
        model.file = "services: broken"
        await #expect(throws: APIError.self) { try await model.save(options: model.defaultOptions) }
        #expect(model.file == "services: broken")
        #expect(model.isDirty)
    }

    @Test func saveKeepsUntouchedVariablesAndPrune() async throws {
        let fake = FakePortainer()
        let model = StackEditorModel(env: 3, client: fake, stack: media, file: "a\n")
        model.file = "b\n"
        #expect(model.defaultOptions == StackDeployOptions(repull: false, prune: true))
        try await model.save(options: model.defaultOptions)
        #expect(await fake.calls.contains("update stack 2 env=3 file=b\n vars=TZ=UTC,PUID=1000 repull=false prune=true"))
        #expect(!model.isDirty)
    }

    @Test func editorSeesChangesMadeInPortainer() async throws {
        let fake = FakePortainer()
        await fake.set(stacks: [media], env: 3)
        await fake.set(file: "a\n", stack: 2)
        let model = StackEditorModel(env: 3, client: fake, stack: media, file: "a\n")
        model.file = "mine\n"
        #expect(try await !model.changedInPortainer())
        await fake.set(file: "theirs\n", stack: 2)
        #expect(try await model.changedInPortainer())
        await fake.set(file: "a\n", stack: 2)
        await fake.set(stacks: [PortainerStack(id: 2, name: "media", endpointID: 3)], env: 3)
        #expect(try await model.changedInPortainer())
    }
}
