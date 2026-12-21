# Services shaped like Sonarr and Radarr

Read [adding-a-service.md](adding-a-service.md) first. Its steps and house rules all apply. This guide covers what changes when a service shares the *arr API shape: what `LibraryManagerCore` and `LibraryManagerUI` already provide, and what differs.

Paths are relative to `Packages/Modules/`.

## Is it arr-shaped?

It is when it has most of these:

- An `X-Api-Key` header and `GET /ping` answering `{"status": "OK"}`.
- `system/status`, `tag`, `command` and `command/{id}` under one API version prefix.
- `PUT` replaces the whole resource.
- Paged lists as `{page, pageSize, totalRecords, records}`.

There are two kinds of arr-shaped services:

- **Library arrs:** Sonarr (series), Radarr (movies), Lidarr (music) and Readarr (books). They manage a library of items with files, quality profiles, root folders, a queue, history, calendar and Wanted → Missing. A library arr adds a section to the Library tab.
- **Arrs that aren't libraries:** Prowlarr. It manages indexers and searches them for the other arrs. It has no files, profiles, root folders, queue, calendar or Missing.

`Core` already speaks the arr connection model: `X-Api-Key` in `HTTPClient`, `/ping` in `URLProber`, and the API key in `Connection`. An arr-shaped service needs no sign-in work.

## API versions

Sonarr and Radarr use `api/v3`. Lidarr, Readarr and Prowlarr use `api/v1`. `APIVersion` (`Sources/LibraryManagerCore/APIVersion.swift`) names the prefix, and the shared endpoints in `ManagerAPI` (`Sources/LibraryManagerCore/ManagerAPI.swift`), `CoverImages` and `ArrStatusSource` take a `version` that defaults to v3. Pass the service's version on every shared call, and add a client test that its calls send the right prefix. Check each endpoint against the service's source.

Never copy `ManagerAPI` into a service target with other paths. Two copies drift apart.

## Shared pieces for every arr

| Piece | Where | Use |
|---|---|---|
| Lenient models, raw-JSON `patch` | `ManagerModels.swift`, `HTTPClient.patch` in `ManagerAPI.swift` | Safe writes and lenient arrays |
| `SystemStatus` | `ManagerModels.swift` | `testConnection` returns its `version` |
| `ArrStatusSource` | `ArrStatusSource.swift` | Return it from `statusSource(for:context:)` with the kind's `APIVersion`: version, update and `health` warnings on Home's Status and Warnings cards |
| Commands: `ManagerAPI.command`, `commandStatus`, `commandID(from:)`, `CommandTracker`, `CommandStatus`, `CommandOutcome` | `ManagerAPI.swift`, `CommandTracker.swift`, `Release.swift` | Start a server command and follow it |
| Banner words: `CommandFeedback`, `SearchFeedback` | `CommandFeedback.swift`, `SearchFeedback.swift` | With `FeedbackCenter.command` / `.search` (`Sources/LibraryManagerUI/SearchFeedback+Run.swift`) |
| Tags: `MediaTag`, `TagSource`, `TagPicker`, `BulkTagsSheet` | `MediaTag.swift`, `Sources/LibraryManagerUI/MediaEditSheet.swift`, `BulkEditViews.swift` | Every arr has `tag` |
| Paging: `PagedRecords`, `MissingList`, `MissingPagingRow` | `History.swift`, `MissingList.swift`, `Sources/LibraryManagerUI/MissingPagingRow.swift` | Any paged list, not only Missing |
| History: `HistoryFields` and `historyItem(...)` | `History.swift` | Map records to the shared `HistoryItem` for Activity's History (`HistorySource` in `Sources/Core/Aggregation/HistoryItem.swift`) |
| Queue status: `activityStatus(status:trackedDownloadState:)`, `TimeLeftParser` | `ActivityStatusMapping.swift`, `TimeLeftParser.swift` | Map queue records to `ActivityItem` |
| Select mode and bulk UI: `SelectableRow`, `BulkEditMenu`, `BulkDeleteButton`, `BulkChoiceSheet`, `BulkDeleteSheet` | `Sources/LibraryManagerUI/BulkEditViews.swift` | Any list with a mass editor |

## Shared pieces for library arrs

These assume a library with files. Each takes the service's own resource names:

- **Files:** `MediaFile`, `FileText`, `FileCard`, `FileDetailsScreen`, `FileEditDraft` / `FileEditForm`, `FileSelection` and the file delete confirmation. `FileResource` in `ManagerAPI.swift` has `episodeFile`, `movieFile` and `trackFile`; a new library adds its own case (such as `bookFile`). Media-specific fields that don't fit `MediaFile` stay in the raw JSON.
- **Adding items:** `AddMediaOptionsModel`, `AddMediaOptionsForm`, `AddMediaSearchScreen`, `FolderPath`, `QualityProfile`, `RootFolder`. Lidarr and Readarr also have metadata profiles, which need an extra picker.
- **Edit and mass edit:** `MediaEditLists`, `MediaEditSheet`, `MediaPathRows`, `TagMode`, `MediaDeletePrompt`. The editor endpoints follow one pattern (`series/editor`, `movie/editor`, `artist/editor`).
- **Release search:** `Release`, `ReleaseList`, `ReleaseFilter`, `ReleaseSearching`, `InteractiveSearchScreen`, `ReleaseCard`, `ReleaseFilterSheet`. Implement `ReleaseSearching` for the service's item, as `EpisodeReleaseSearch` and `MovieReleaseSearch` do. Check `Release` against the service's release resource first.
- **Several servers:** the library model takes `[ServerClient<any <Name>Servicing>]` and holds `Served<Item>` rows (see `SeriesLibraryModel` and `MovieLibraryModel`). Merged sorting breaks ties by server name. `MissingList(servers:pageSize:order:load:)` merges Missing across servers with `MissingMerge`, which needs the service's own Missing order as a complete comparison (`Episode.missingOrder`, `Movie.missingOrder`). Search All with several servers starts one command per server.
- **Rename and manual import:** `RenamePreview`, `RenameFilesSheet`, `ManualImportFile`, `ManualImportModel`, `ManagerManualImporter`, `ManualImportScreen`, `ImportFolderSheet`.
  - `ImportKind` has `series`, `movie` and `artist`; a new library adds its own case.
  - `ManualImportFile` uses Sonarr's and Radarr's field names. Check the service's `manualimport` resource and map its differences.
  - Import modes are `ImportMode.copy` ("Hardlink/Copy Files", the default) and `.move` ("Move Files"), as in Radarr's own UI. There is no "Auto". Import Automatically sends `importMode: "copy"` with the scan command (`ImportKind.scanCommand`), so it never moves files.
- **Wanted → Missing:** `MissingList` plus the service's own `wanted/missing` sort keys and search-all command name (`MissingEpisodeSearch`, `MissingMoviesSearch`, `MissingAlbumSearch`).
- **Library list and grid:** the list screen goes in the Library as a `LibrarySection`. Put `LibrarySwitchRow()` as the list's first row (`listHeaderRow()`) and at the top of the grid, add `.librarySwitchInset(<nothing on screen>)` for loading, failed and empty states, and end Select mode when `isLibrarySectionActive` turns false. Offer List and Grid with `LibraryLayout` in Sort and Filter, stored once for all sections as `library.layout`, and build cards with `PosterCard` and `posterGridColumns` (see `SeriesListScreen` and `MovieListScreen`).
- **Detail header:** the poster, title and facts line, then the quality profile as a `ProfileChip` that opens Edit (`QualityProfile.name(of:in:)`).
- **Empty filters:** `FilterEmptyText` with a Show All button, as in `SeriesListScreen`.
- **Images:** `CoverImages.source(_:type:connection:)` for posters. `PosterView` loads again, sharper, when a card grows. Lidarr and Readarr use cover types like `cover`, so check the cover types the service sends.

`RadarrCore` and `RadarrUI` are the structure to follow for a service with one item level (Readarr books). `SonarrCore`/`SonarrUI` and `LidarrCore`/`LidarrUI` show nested levels (series, season, episode; artist, album, track).

### Lidarr specifics

Lidarr (`LidarrCore`, `LidarrUI`) differs from Sonarr and Radarr in these ways:

- **Covers:** the server hands out its local cover URL even when its own download failed, so it can answer 404. `ImageSource` carries `fallbacks`, and `CoverImages.source` falls back to the public `remoteUrl`. `resizedHeight:` asks for the server's small copies (`poster-500.jpg`, `cover-500.jpg`), as the web UI does. Lookup results load the public copy first, with the server's `MediaCoverProxy` as fallback. Music art Lidarr has none for comes from Apple Music and Deezer, matched by MusicBrainz ID only (`Sources/Core/ExternalArt.swift`), with a switch in the Lidarr server editor (on by default).
- **Files:** `trackfile` has no `relativePath` and no languages; `FileCard` shows the file name. Audio facts come as text (`audioBitRate: "320 kbps"`, `audioBits`, `audioSampleRate`), and "0 kbps"-style values mean unknown. Use `FileEditForm(showsLanguages: false)`.
- **Editing file quality:** there's no `PUT trackfile/bulk`. `PUT trackfile/editor` replaces the whole quality, revision included, so `updateTrackFiles(_ files:_:)` sends one request per revision, which keeps Proper and Repack.
- **Manual import:** files carry artist, album, `albumReleaseId` (the edition) and tracks. Send null, not 0, for an unknown album or release; the server then matches the edition and the tracks itself on re-check. Track choices load by edition (`track?albumReleaseId=`), never by album, so picks always belong to the chosen edition. The scan command is `DownloadedAlbumsScan`.
- **Rename:** previews carry `trackFileId`; the command is `RenameFiles {artistId, files}`.
- **Missing:** albums, `MissingAlbumSearch`, sorted by `releaseDate` (newest first, undated last).
- **Add** searches artists only.

## Prowlarr: an arr that isn't a library

Prowlarr (`ProwlarrCore`, `ProwlarrUI`) uses the connection, commands, tags, paging and history pieces above and none of the library types. It appears as an Indexers card on Home that opens the Prowlarr screen, an Indexers switch in Activity, and its health warnings on Home.

| Prowlarr | API (v1) | In Foyer |
|---|---|---|
| Connection test | `GET api/v1/system/status` | `testConnection` → `SystemStatus.version` |
| Indexers | `GET api/v1/indexer`, `GET api/v1/indexerstatus` | The indexer list with health. Enable and disable go through the raw-JSON `patch`, because indexer settings are large and service-specific |
| Indexer test | `POST api/v1/indexer/test` with the indexer's resource | A row action, with the result in the banner (an X when it fails) |
| Test All | `POST api/v1/indexer/testall` | Answers 400 with every result when any indexer fails, so its endpoint sets `Endpoint.acceptedStatuses` |
| Search | `GET api/v1/search?query=&categories=&indexerIds=` | The search screen, with its own `ProwlarrRelease` model |
| Grab | `POST api/v1/search` with the result | A row action, through `feedback.run` |
| History | `GET api/v1/history` (paged) | Prowlarr's own history screen, with its event types |
| Stats | `GET api/v1/indexerstats` | A read-only section |
| Apps (the arrs it syncs to) | `GET api/v1/applications` | A read-only list, plus Sync App Indexers. Editing goes to the web UI |

Prowlarr returns `nil` from `calendarSource`, `activitySource` (it has no download queue), `detailView(mediaID:...)` and `manualImportView`, and has no files, quality profiles, root folders, Missing or rename.

Its web links (`ServiceKind.webLinks`) cover the parts of Prowlarr's settings the app leaves to the web UI, such as adding and editing indexers, indexer proxies, download clients, notifications and system.

## Checklist (in addition to adding-a-service.md)

- [ ] Every shared call passes the service's `APIVersion`; a client test pins the prefix.
- [ ] Only the pieces the service really has are used. Library pieces aren't forced onto a non-library service.
- [ ] Shared enums (`FileResource`, `ImportKind`, `HistoryEvent`) gained cases only where needed, each with a test.
- [ ] Every endpoint checked against the service's source.
- [ ] Several ticked servers work for the library and Missing, with the service's own Missing order.
