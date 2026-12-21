import Core
import Foundation
import Observation

/// The latest live CPU, RAM and temperature per SSH machine. Home
/// runs the readers while it's on screen; the card and the machine header lay the readings
/// over Beszel's numbers with `MachineSummary.applyingLive`.
@MainActor
@Observable
public final class LiveMetricsCenter {
    public static let shared = LiveMetricsCenter()

    public private(set) var readings: [MachineID: LiveReading] = [:]

    public init() {}

    /// Reads every stream until the task is cancelled; readings go when their stream ends.
    public func run(_ streams: [(id: MachineID, readings: AsyncStream<LiveReading>)]) async {
        let tasks = streams.map { id, stream in
            Task { @MainActor [weak self] in
                for await reading in stream {
                    self?.readings[id] = reading
                }
                self?.readings[id] = nil
            }
        }
        await withTaskCancellationHandler {
            for task in tasks { await task.value }
        } onCancel: {
            for task in tasks { task.cancel() }
        }
    }
}
