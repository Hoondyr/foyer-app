import Foundation
import Observation

/// Every machine from every machine source, for Home. Sources load at once; one
/// that fails is named in `failures` and doesn't hide the others.
@MainActor
@Observable
public final class MachinesModel {
    public private(set) var machines: Loadable<[MachineSummary]> = .idle
    public private(set) var failures: [ServerFailure] = []

    @ObservationIgnored private let sources: [(server: ServerTag, source: any MachineSource)]

    public init(sources: [(server: ServerTag, source: any MachineSource)]) {
        self.sources = sources
    }

    public func load() async {
        let previous = machines.value
        machines = .loading(previous: previous)
        // Each child returns its own server with its answer: never match answers back by order.
        let answers = await withTaskGroup(of: (ServerTag, Result<[MachineSummary], APIError>).self) { group in
            for (server, source) in sources {
                group.addTask {
                    do throws(APIError) {
                        return (server, .success(try await source.machines()))
                    } catch {
                        return (server, .failure(error))
                    }
                }
            }
            var all: [(ServerTag, Result<[MachineSummary], APIError>)] = []
            for await answer in group { all.append(answer) }
            return all
        }
        let errors = answers.compactMap { server, result -> ServerFailure? in
            if case let .failure(error) = result { return ServerFailure(server: server, error: error) }
            return nil
        }
        if Task.isCancelled || errors.contains(where: { $0.error == .cancelled }) {
            machines = .restoring(previous)
            return
        }
        let found = answers.flatMap { _, result in (try? result.get()) ?? [] }
        // Keep the sources' own order for the banner, whichever answered first.
        failures = sources.compactMap { server, _ in errors.first { $0.server == server } }
        if let first = failures.first, failures.count == sources.count {
            machines = .failed(first.error, previous: previous)
        } else {
            machines = .loaded(Self.sorted(found))
        }
    }

    /// Down machines first, then paused, pending, up; then by name.
    nonisolated public static func sorted(_ machines: [MachineSummary]) -> [MachineSummary] {
        machines.sorted { a, b in
            if a.status.sortRank != b.status.sortRank { return a.status.sortRank < b.status.sortRank }
            let order = a.name.localizedCaseInsensitiveCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            return a.serverName.localizedCaseInsensitiveCompare(b.serverName) == .orderedAscending
        }
    }
}
