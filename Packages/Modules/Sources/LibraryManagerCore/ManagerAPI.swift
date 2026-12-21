import Core
import Foundation

/// The file resources the servers expose: episode files on Sonarr, movie files on Radarr, track files on Lidarr.
public enum FileResource: Sendable {
    case episodeFile, movieFile, trackFile

    public var path: String {
        switch self {
        case .episodeFile: "api/v3/episodefile"
        case .movieFile: "api/v3/moviefile"
        case .trackFile: "api/v1/trackfile"
        }
    }

    /// The id list key in a bulk request.
    public var bulkKey: String {
        switch self {
        case .episodeFile: "episodeFileIds"
        case .movieFile: "movieFileIds"
        case .trackFile: "trackFileIds"
        }
    }
}

/// Endpoints that are identical on every arr. Sonarr and Radarr use the v3 default; Lidarr passes `.v1`.
public enum ManagerAPI {
    public static func systemStatus(version: APIVersion = .v3) -> Endpoint<SystemStatus> { .json(.get, "\(version.prefix)/system/status") }
    public static func qualityProfiles(version: APIVersion = .v3) -> Endpoint<[QualityProfile]> { .json(.get, "\(version.prefix)/qualityprofile") }
    public static func rootFolders(version: APIVersion = .v3) -> Endpoint<[RootFolder]> { .json(.get, "\(version.prefix)/rootfolder") }

    /// POST api/v3/command with a body such as `{"name": "SeriesSearch", "seriesId": 1}`.
    public static func command(_ body: JSONValue, version: APIVersion = .v3) -> Endpoint<JSONValue> { .raw(.post, "\(version.prefix)/command", body: body) }

    public static func deleteQueueItem(id: Int, blocklist: Bool, version: APIVersion = .v3) -> Endpoint<EmptyResponse> {
        .empty(.delete, "\(version.prefix)/queue/\(id)", query: [
            URLQueryItem(name: "removeFromClient", value: "true"),
            URLQueryItem(name: "blocklist", value: blocklist ? "true" : "false"),
        ])
    }

    /// GET api/v3/release: asks the server to search every indexer now, so it can take a while.
    public static func releases(_ query: [URLQueryItem], version: APIVersion = .v3) -> Endpoint<[Release]> {
        var endpoint = Endpoint<[Release]>.json(.get, "\(version.prefix)/release", query: query)
        endpoint.timeout = 120
        return endpoint
    }

    /// POST api/v3/release sends a release from the server's search cache to the download client.
    public static func grab(_ release: Release, version: APIVersion = .v3) -> Endpoint<JSONValue> {
        .raw(.post, "\(version.prefix)/release", body: JSONValue.object([
            "guid": .string(release.guid), "indexerId": .number(Double(release.indexerId)),
        ]))
    }

    public static func commandStatus(id: Int, version: APIVersion = .v3) -> Endpoint<CommandStatus> { .json(.get, "\(version.prefix)/command/\(id)") }

    /// The id in a command POST reply, if the server sent one.
    public static func commandID(from reply: JSONValue) -> Int? {
        if case let .number(value)? = reply["id"] { return Int(exactly: value) }
        return nil
    }

    /// GET api/v3/manualimport: the files the server finds for a download.
    public static func manualImportFiles(_ source: ImportSource, version: APIVersion = .v3) -> Endpoint<[ManualImportFile]> {
        let query: [URLQueryItem] = switch source {
        case let .download(id):
            [URLQueryItem(name: "downloadId", value: id), URLQueryItem(name: "filterExistingFiles", value: "false")]
        case let .folder(path):
            // A folder may hold files already in the library; the web UI hides those too.
            [URLQueryItem(name: "folder", value: path), URLQueryItem(name: "filterExistingFiles", value: "true")]
        }
        var endpoint = Endpoint<[ManualImportFile]>.json(.get, "\(version.prefix)/manualimport", query: query)
        endpoint.timeout = 120
        return endpoint
    }

    /// GET api/v3/filesystem: the folders inside `path` on the server.
    public static func fileSystem(path: String, version: APIVersion = .v3) -> Endpoint<FolderListing> {
        .json(.get, "\(version.prefix)/filesystem", query: [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "includeFiles", value: "false"),
            URLQueryItem(name: "allowFoldersWithoutTrailingSlashes", value: "true"),
        ])
    }

    /// POST api/v3/manualimport: re-checks edited files and returns them with fresh rejections.
    public static func reprocess(_ items: [JSONValue], version: APIVersion = .v3) -> Endpoint<[ManualImportFile]> {
        .json(.post, "\(version.prefix)/manualimport", body: JSONValue.array(items))
    }

    public static func qualityDefinitions(version: APIVersion = .v3) -> Endpoint<[QualityOption]> { .json(.get, "\(version.prefix)/qualitydefinition") }
    public static func languages(version: APIVersion = .v3) -> Endpoint<[LanguageOption]> { .json(.get, "\(version.prefix)/language") }

    /// DELETE one file from disk.
    public static func deleteFile(_ resource: FileResource, id: Int) -> Endpoint<EmptyResponse> {
        .empty(.delete, "\(resource.path)/\(id)")
    }

    /// DELETE several files from disk in one request.
    public static func deleteFiles(_ resource: FileResource, ids: [Int]) -> Endpoint<EmptyResponse> {
        .empty(.delete, "\(resource.path)/bulk", body: JSONValue.object([resource.bulkKey: .array(ids.map { .number(Double($0)) })]))
    }

    /// GET the server's JSON for these files, e.g. `episodefile?episodeFileIds=4&episodeFileIds=5`.
    public static func files(_ resource: FileResource, ids: [Int]) -> Endpoint<JSONValue> {
        .raw(.get, resource.path, query: ids.map { URLQueryItem(name: resource.bulkKey, value: String($0)) })
    }

    /// PUT edited files back in one request.
    public static func updateFiles(_ resource: FileResource, _ files: [JSONValue]) -> Endpoint<JSONValue> {
        .raw(.put, "\(resource.path)/bulk", body: JSONValue.array(files))
    }

    public static func tags(version: APIVersion = .v3) -> Endpoint<[MediaTag]> { .json(.get, "\(version.prefix)/tag") }
    public static func createTag(label: String, version: APIVersion = .v3) -> Endpoint<MediaTag> { .json(.post, "\(version.prefix)/tag", body: JSONValue.object(["label": .string(label)])) }

    /// POST history/failed/{id}: marks a grab as failed, so the server blocklists the release.
    public static func markHistoryFailed(id: Int, version: APIVersion = .v3) -> Endpoint<EmptyResponse> { .empty(.post, "\(version.prefix)/history/failed/\(id)") }

    public static func get(_ path: String) -> Endpoint<JSONValue> { .raw(.get, path) }
    public static func put(_ path: String, _ body: JSONValue) -> Endpoint<JSONValue> { .raw(.put, path, body: body) }
    public static func put(_ path: String, query: [URLQueryItem], _ body: JSONValue) -> Endpoint<JSONValue> { .raw(.put, path, query: query, body: body) }
}

extension HTTPClient {
    /// Fetches a resource as raw JSON, applies `change`, and PUTs the whole thing back,
    /// so fields the app does not model are sent back untouched.
    public func patch(_ path: String, on connection: Connection, _ change: (inout JSONValue) -> Void) async throws(APIError) {
        try await patch(path, query: [], on: connection, change)
    }

    /// The same round trip with a query on the PUT only, such as `moveFiles=true`.
    public func patch(_ path: String, query: [URLQueryItem], on connection: Connection, _ change: (inout JSONValue) -> Void) async throws(APIError) {
        var resource = try await send(ManagerAPI.get(path), on: connection)
        change(&resource)
        _ = try await send(ManagerAPI.put(path, query: query, resource), on: connection)
    }

    /// Applies an edit to files: fetches the server's JSON for them, replaces only the edited
    /// fields, and sends back the files the server returned. Sends nothing for no ids or no change.
    public func updateFiles(_ resource: FileResource, ids: [Int], with edit: FileEdit, on connection: Connection) async throws(APIError) {
        guard !ids.isEmpty, !edit.isEmpty else { return }
        let current = try await send(ManagerAPI.files(resource, ids: ids), on: connection)
        guard case let .array(files) = current, !files.isEmpty else { return }
        _ = try await send(ManagerAPI.updateFiles(resource, files.map(edit.apply)), on: connection)
    }

    /// Deletes files from disk: nothing for no ids, the single endpoint for one, the bulk endpoint for more.
    public func deleteFiles(_ resource: FileResource, ids: [Int], on connection: Connection) async throws(APIError) {
        switch ids.count {
        case 0: return
        case 1: _ = try await send(ManagerAPI.deleteFile(resource, id: ids[0]), on: connection)
        default: _ = try await send(ManagerAPI.deleteFiles(resource, ids: ids), on: connection)
        }
    }
}
