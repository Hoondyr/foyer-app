import Core
import Foundation
import SwiftUI

/// The Library's server menu: a tick per server, so several can show at once. The label is the
/// ticked server's name, or "2 Servers" with several. The last ticked server can't be unticked.
public struct ServerTickMenu: View {
    let instances: [ServiceInstance]
    let ticked: [UUID]
    let onChange: ([UUID]) -> Void

    public init(instances: [ServiceInstance], ticked: [UUID], onChange: @escaping ([UUID]) -> Void) {
        self.instances = instances
        self.ticked = ticked
        self.onChange = onChange
    }

    private var label: String {
        if ticked.count == 1, let one = instances.first(where: { $0.id == ticked[0] }) { return one.name }
        return "\(ticked.count) Servers"
    }

    public var body: some View {
        Menu(label, systemImage: "server.rack") {
            ForEach(instances) { instance in
                Toggle(instance.name, isOn: Binding(
                    get: { ticked.contains(instance.id) },
                    set: { _ in onChange(ServerTicks.toggle(instance.id, in: ticked, available: instances.map(\.id))) }
                ))
                .disabled(ticked == [instance.id])
            }
        }
        .menuActionDismissBehavior(.disabled)
    }
}

/// Opens a connection to each ticked server at the same time, in server order. Each answer
/// carries its own server, never matched back up by position (see 12b's Release-only mix-up).
public enum TickedConnections {
    private struct Answer: Sendable {
        let position: Int
        let instance: ServiceInstance
        let result: Result<Connection, APIError>
    }

    public static func connect(_ instances: [ServiceInstance], context: ServiceContext) async -> [(ServiceInstance, Result<Connection, APIError>)] {
        await withTaskGroup(of: Answer.self) { group in
            for position in instances.indices {
                let instance = instances[position]
                group.addTask { [instance, position] in
                    let result: Result<Connection, APIError>
                    do {
                        result = .success(try await context.connections.connection(for: instance))
                    } catch let error as APIError {
                        result = .failure(error)
                    } catch {
                        result = .failure(.cancelled)
                    }
                    return Answer(position: position, instance: instance, result: result)
                }
            }
            var answers: [Answer] = []
            for await answer in group { answers.append(answer) }
            answers.sort { $0.position < $1.position }
            return answers.map { ($0.instance, $0.result) }
        }
    }
}

/// What a Library root last showed: the ticked servers' keys and which of them connected.
public struct ShownServers: Hashable {
    public let key: [InstanceLoadKey]
    public let connected: [UUID]

    public init(key: [InstanceLoadKey], connected: [UUID]) {
        self.key = key
        self.connected = connected
    }
}

/// A Library root's load task id: the ticked servers, plus a counter to retry unreachable ones.
public struct RootLoadID: Hashable {
    public let key: [InstanceLoadKey]
    public let retry: Int

    public init(key: [InstanceLoadKey], retry: Int) {
        self.key = key
        self.retry = retry
    }
}

extension EnvironmentValues {
    /// Set by a Library root: tries ticked servers that couldn't be reached again.
    @Entry public var retryServerConnections: @MainActor () -> Void = {}
}
