import Core
import Foundation
import Observation

/// The lists Edit Series and Edit Movie pick from. Each list loads on its own, so one failing
/// doesn't leave the others empty.
@MainActor
@Observable
public final class MediaEditLists {
    public private(set) var profiles: [QualityProfile] = []
    public private(set) var roots: [RootFolder] = []
    /// The tag picker binds to this and adds tags it creates.
    public var tags: [MediaTag] = []
    /// The first failure, so the form can report it once. Cancelled loads aren't failures.
    public private(set) var error: APIError?

    @ObservationIgnored private let loadProfiles: @Sendable () async throws(APIError) -> [QualityProfile]
    @ObservationIgnored private let loadRoots: @Sendable () async throws(APIError) -> [RootFolder]
    @ObservationIgnored private let loadTags: @Sendable () async throws(APIError) -> [MediaTag]

    public init(
        profiles: @escaping @Sendable () async throws(APIError) -> [QualityProfile],
        roots: @escaping @Sendable () async throws(APIError) -> [RootFolder],
        tags: @escaping @Sendable () async throws(APIError) -> [MediaTag]
    ) {
        loadProfiles = profiles
        loadRoots = roots
        loadTags = tags
    }

    public func load() async {
        error = nil
        async let profilesResult = Self.result(loadProfiles)
        async let rootsResult = Self.result(loadRoots)
        async let tagsResult = Self.result(loadTags)
        let (p, r, t) = await (profilesResult, rootsResult, tagsResult)
        if case let .success(value) = p { profiles = value } else { note(p) }
        if case let .success(value) = r { roots = value } else { note(r) }
        if case let .success(value) = t {
            // Keep a tag created while the list was loading, without listing it twice.
            let ids = Set(value.map(\.id))
            tags = value + tags.filter { !ids.contains($0.id) }
        } else {
            note(t)
        }
    }

    private func note<T>(_ result: Result<T, APIError>) {
        if case let .failure(failure) = result, failure != .cancelled, error == nil { error = failure }
    }

    private nonisolated static func result<T: Sendable>(_ load: @Sendable () async throws(APIError) -> T) async -> Result<T, APIError> {
        do throws(APIError) { return .success(try await load()) } catch { return .failure(error) }
    }
}
