/// Runs async operations one after another, in the order they were started. Used for
/// server writes that read-modify-write the same resource, so two quick taps can't race.
@MainActor
public final class SerialQueue {
    private var tail: Task<Void, Never>?

    public init() {}

    public func run(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        tail = task
        await task.value
    }
}
