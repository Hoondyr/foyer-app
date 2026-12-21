import Foundation

/// A server as lists show it: its id and its name for labels and banners.
public struct ServerTag: Hashable, Sendable {
    public let id: UUID
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

/// A server that didn't answer, for the banner.
public struct ServerFailure: Sendable, Equatable {
    public let server: ServerTag
    public let error: APIError

    public init(server: ServerTag, error: APIError) {
        self.server = server
        self.error = error
    }
}
