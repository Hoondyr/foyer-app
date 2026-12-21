import Core
import Foundation
import PortainerCore
import TerminalUI

/// A shell in a container through Portainer: an exec, then its WebSocket (signed in with the
/// access token), bytes both ways, and the size through Portainer's exec resize.
struct ConsoleTransport: TerminalTransport {
    let client: any PortainerServicing
    let env: Int
    let container: String
    let name: String

    var key: String { "console.\(env).\(container)" }
    var title: String { name }
    var host: String { "Container" }

    func run(size: TerminalSize, input: AsyncStream<TerminalInput>, events: TerminalEvents) async throws {
        let console = try await client.openConsole(env: env, id: container)
        var request = URLRequest(url: console.url)
        request.setValue(console.apiKey, forHTTPHeaderField: "X-API-Key")
        let socket = URLSession.foyer.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        await events.ready()
        let client = client, env = env
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for await event in input {
                    switch event {
                    case let .bytes(bytes):
                        let data = Data(bytes)
                        let message: URLSessionWebSocketTask.Message = String(data: data, encoding: .utf8).map { .string($0) } ?? .data(data)
                        try await socket.send(message)
                    case let .resize(cols, rows):
                        try? await client.resizeExec(env: env, exec: console.exec, cols: cols, rows: rows)
                    }
                }
            }
            group.addTask {
                var sized = false
                do {
                    while true {
                        let message = try await socket.receive()
                        // Docker resizes only a running exec: the first output says it runs.
                        if !sized {
                            sized = true
                            try? await client.resizeExec(env: env, exec: console.exec, cols: size.cols, rows: size.rows)
                        }
                        switch message {
                        case let .string(text): await events.output(Array(text.utf8))
                        case let .data(data): await events.output(Array(data))
                        @unknown default: break
                        }
                    }
                } catch {
                    // Portainer closes the socket when the shell exits: a normal end once it ran.
                    if sized { return }
                    throw error
                }
            }
            _ = try await group.next()
            // receive() doesn't stop for task cancellation; closing the socket ends it.
            socket.cancel(with: .normalClosure, reason: nil)
            group.cancelAll()
        }
    }

    func message(for error: any Error) -> String {
        if let error = error as? APIError { return error.userMessage }
        if (error as? URLError)?.code == .badServerResponse { return "Portainer refused the console. Is the container running?" }
        if let closed = error as? URLError, closed.code == .networkConnectionLost { return "The shell ended" }
        return "The console ended: \(error.localizedDescription)"
    }
}
