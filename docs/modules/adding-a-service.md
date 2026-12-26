# Adding a service to Foyer

This is the guide for adding a new service (qBittorrent, Readarr, Autobrr…). Follow the steps in order. Each one points at existing code that shows how it's done. Paths are relative to `Packages/Modules/` unless they start with `App/`, `docs/` or `.github/`.

If the service has the *arr API shape (`api/v1` or `api/v3`, `X-Api-Key`, `/ping`, `command`), also read [arr-shaped-services.md](arr-shaped-services.md). That guide says what you can reuse as is.

## Where a service shows up

- A library service (Sonarr, Radarr, Lidarr) adds a section to the one Library tab.
- An add-on service (Bazarr) adds parts inside another kind's screens through the add-on hooks.
- A machine service (Beszel, Portainer, SSH) adds machines to Home's Machines card and tiles to the machine screen through the machine hooks.
- Any service can add Home cards (Prowlarr's Indexers, Tracearr's Now Playing and Today, Seerr's Requests), a button in Home's top bar (Seerr's Discover), a switch in Activity (Prowlarr's Indexers) and notification kinds.

A service that fits none of these needs its own design before any code is written.

## Before you start

1. Read `CLAUDE.md`, this guide and `docs/ui/guidelines.md`.
2. Write a short design first: where the service shows up, which screens it has, and which endpoints it uses.
3. Check the service's API against its own source code or official API docs, not memory. List the endpoints you rely on, with the fields you read and write.
4. Work on a branch with a meaningful name, for example `feat/qbittorrent`.

## Step 1: Package targets

A service is two targets in `Package.swift`:

- **`<Name>Core`**: Foundation only, builds on Linux. Holds models, the client, and the testable logic: view models, filters, draft-to-request code.
- **`<Name>UI`**: SwiftUI, Apple only (inside the `#if !os(Linux)` block). Holds the screens and the `ServiceModule`.

Copy the shape of `SonarrCore` and `SonarrUI`:

- `<Name>Core` depends on `Core`. Only arr-shaped services also depend on `LibraryManagerCore`.
- `<Name>UI` depends on `<Name>Core` and `SharedUI`. Arr-shaped services use `LibraryManagerUI` instead, which brings `SharedUI` with it.
- Add a `<Name>CoreTests` test target that depends on `<Name>Core` and `TestSupport`, with `resources: [.copy("Fixtures")]`.
- Add the `<Name>Core` product, plus the `<Name>UI` product in the Apple-only block.

Rules:
- `Core` and `SharedUI` never import a service target or `LibraryManagerCore`. When shared UI needs something from a service, add an optional hook to `ServiceModule` with a default of `nil`. `historySource` and `manualImportView` are the examples.
- No third-party dependencies.

## Step 2: Register the service

1. **Kind.** Declare a `ServiceKind` as a `static let kind` on your module (see `SonarrModule.kind` in `Sources/SonarrUI/SonarrModule.swift`). It has:
   - `id`: lowercase and stable. It is saved with every instance, so never change it.
   - `displayName` and `systemImage`.
   - `defaultPort`: used to prefill the address field. See `DefaultAddresses.prefill` in `Sources/Core/Instances/DefaultAddresses.swift`.
   - `webLinks`: see Step 8.
2. **Module.** Implement `ServiceModule` (`Sources/SharedUI/ServiceModule.swift`) in `<Name>UI` as a `public struct <Name>Module`.
3. **App.** Add `<Name>Module()` to the array in `App/FoyerApp.swift`. Then add the `<Name>UI` product to the app target's dependencies in `project.yml`, next to `SonarrUI`.

Settings → Add Server lists every registered kind, so the service can be added as soon as it is registered.

What a service shows comes from these `ServiceModule` hooks:
- `librarySection(for:context:)`: its `LibrarySection` in the Library tab (an id, a title for the switch, a symbol and the list screen for the ticked servers). It receives every enabled server of its kind. The Library tab shows the switch only when more than one service has a section, and remembers the last one shown (`library.section`).
- `calendarSource(for:context:)` and `activitySource(for:context:)`: rows in the shared Calendar and Activity screens.
- `historySource(for:context:)`: rows in Activity's History.
- `detailView(mediaID:instance:context:)`: an item screen opened from the calendar.
- `manualImportView(for:instance:context:onImported:)`: a sheet opened from a queue item.
- **Add-on hooks** (Bazarr is the example, `Sources/BazarrUI/BazarrModule.swift`). An add-on kind sets `links` on its `ServiceKind` (the kind ids it attaches to, for example `["sonarr", "radarr"]`). Its server form then shows a "<Kind> Server" picker per linked kind, saved in `ServiceInstance.links` (kind id → server id; the only server of a kind is picked by default). Host screens call `AppEnvironment.addOns(for: hostServer)` (`Sources/SharedUI/AddOns.swift`) and place what the add-on's module returns. `instance` in these hooks is the add-on's own server:
  - `movieSection(movieID:instance:context:)`: a section below Files on a movie (Radarr's detail screen).
  - `seriesAddOn(seriesID:instance:context:)`: a `SeriesAddOn` with tags for episode rows (`EpisodeTagView`), an episode sheet (long-press an episode) and a series or season screen (the ⋯ menu and a season's long-press menu). It loads next to the series, never before it.
  - `extraLists(instance:hostKind:context:destination:)`: lists next to Missing in the host's Library section; with any, Missing becomes a "Lists" menu. `destination` is the host's own detail screen for a `MediaRef`, so the add-on never needs the host's routes.
  A host kind that should show add-ons calls these from its screens, as `MovieDetailScreen`, `SeriesDetailScreen` and the two list screens do.
- `serverSettings()` (optional, `@MainActor`, default nil): extra sections for this kind's server editor in Settings, such as Lidarr's missing-art switch.

- **Machine hooks** (Beszel is the example, `Sources/BeszelUI/BeszelModule.swift`):
  - `machineSource(for:context:)`: a `MachineSource` (`Sources/Core/Machines/Machine.swift`) whose `machines()` returns `MachineSummary` cards. `MachineID` is the server plus the source's own key. `MachinesModel` loads every source at once; a failing one is named in `ServerFailuresBanner` and doesn't hide the others.
  - `machineScreen(for:instance:context:)`: the screen a card opens.
  - `ServiceKind.machineLink` (for example `"system/{id}"`, or `"#!/{id}/docker/containers"` for a single-page app; a path starting with `#` becomes the URL fragment) adds "Open in <Kind>" to a card's long-press menu.
  - **Roles and merging.** A `MachineSummary` has a `role`: `.metrics` (Beszel), `.docker` (Portainer) or `.media` (Tracearr). Home runs `MachineMerge.merge` (`Sources/Core/Machines/MachineMerge.swift`) on the loaded list: each Docker machine joins one metrics machine by the link set in Settings > Linked Machines (`MachineLinks`), then name, then host, then `dockerName`. The joined machine is listed in the card's `joined` and its `docker` counts show as the card's Docker line.
  - `machineTiles(for:instance:context:)`: the tiles your module adds to a machine screen (`MachineTile`: title, symbol, badge, `troubled`, an `order` slot such as `.containers` or `.stacks`, and the screen it opens). For a machine of yours joined to another module's card, Home passes them in `EnvironmentValues.machineTiles`; that module's machine screen draws its own tiles plus these with `MachineTileGrid`, under a `MachineHeader`. A machine screen of your own draws yours the same way.
  - `machineShortcuts(for:instance:context:)`: long-press entries on a card (Portainer's **Containers**), each a title, symbol and screen.
  - `machineActions(for:instance:context:)`: entries in the machine screen's More menu (SSH's Reboot and Shut Down), each asking first.
  - `liveMetrics(for:address:)`: live CPU, RAM and temperature while Home is on screen (SSH reads them every 3 seconds).
  - `machineCardDetails(for:instance:context:)`: the line of facts under the name on Home's one-machine card.
- **Home cards** (optional, default none): `homeCards(for:context:)` returns `HomeCard`s with a slot (see `Sources/SharedUI/Home/HomeCard.swift`). A card that hides itself when empty passes a `driver` view that does its loading; Home draws drivers behind the cards. Cards join pull to refresh and the failure banner through `\.homeRegisterRefresh` and `\.homeReportFailures`. Tracearr is the example (`Sources/TracearrUI/HomeCards.swift`).
- **Joining a machine card without being a machine** (Tracearr): set `joinsMachine: true` on the kind so its server form gets the Machine picker, and return a `MachineSummary` with role `.media` from `machineSource`. It joins the picked card (or the one with the same host) like an SSH host and adds its tiles there; with no card to join it is left out.
- **Status hook** (optional, default nil): `statusSource(for:context:)` returns a `ServiceStatusSource` (`Sources/Core/Overview/OverviewModel.swift`) with the server's version, an available update and its health entries, for Home's Status and Warnings cards. Every enabled server gets a status row anyway, timed with the kind's own `probe`; a kind without a status source shows reachability only. Arr-shaped kinds return `ArrStatusSource` (see `arr-shaped-services.md`). Health entries become warnings whose tap opens `HealthWarning.fixPath(source:)` in the web UI: extend that table when a new kind brings checks with their own settings page. When the app has its own screen for a warning, return a `HomeRoute` from `warningRoute(for:instance:)` and Home opens that screen instead (Prowlarr).
- **Notifications** (optional, default none): `alertKinds` lists the kinds this module adds to Settings › Notifications, each with its own switch, and `alertFeeds(for:context:)` returns the feeds checked every 60 seconds while Foyer is open and at each background refresh (`Sources/SharedUI/Notify/`). Seerr's New Request is the example.

Return `nil` for what doesn't apply.

## Step 3: Instances, keys and addresses

You get these for free. Don't rebuild them.

- **Saved servers.** `ServiceInstance` (`Sources/Core/Instances/ServiceInstance.swift`) holds a name, a main URL, an optional fallback URL and an on/off switch. Your code receives instances; it never stores them.
- **Keys.** The API key lives in the Keychain under the instance's id. Your code never reads it directly. `ConnectionProvider.connection(for:)` (`Sources/Core/Networking/ConnectionProvider.swift`) returns a `Connection` (base URL plus key) that is ready to use.
- **Main and fallback URLs.** `FailoverConnectionProvider` picks whichever URL answers and remembers it. A Library section reloads when the route changes, because `InstanceLoadKey` includes `AppEnvironment.routeRevision(for:)`.
- **Several servers of one kind.** The user can tick several servers in a section and see them merged. Copy `SonarrLibraryRoot` / `RadarrLibraryRoot`:
  - `ServerTicks` (`Sources/SharedUI/ServerTicks.swift`) keeps the ticks in `@AppStorage("<kind>.tickedInstances")`. The last ticked server can't be unticked.
  - `ServerTickMenu` (`Sources/SharedUI/ServerTickMenu.swift`) goes on the leading side of the toolbar when there is more than one server. Its label is the server's name, or "2 Servers".
  - `TickedConnections.connect` opens every ticked server at once. A server that can't connect is shown in the banner and doesn't hide the others. `.task(id: RootLoadID(...))` loads, `LoadGate` drops stale loads, and `ShownServers` says what is on screen. `\.retryServerConnections` lets pull-to-refresh try unreachable servers again.
  - Each session carries its server's `ServerTag` (id and name). Pass the sessions and the `connectFailures` to the list screens.
- **Identity is per server.** The same show on two servers is two rows. Rows, selections and routes use `ServedID(server:item:)` and `Served<Item>` (`Sources/LibraryManagerCore/Served.swift`), never the bare item id. Route values carry the server (`SeriesRoute(server:id:)`), and every screen behind a row acts on that row's server only.

**Sign-in.** `ServiceKind.signIn` says how a kind's servers sign in, and the server form shows the matching fields:
- `.apiKey` (default): the API key field. `HTTPClient` sends it as `X-Api-Key`.
- `.emailPassword` (Beszel): a Password | API Key switch. The Keychain holds a `LoginSecret` (`Sources/Core/Instances/SignIn.swift`): `LoginSecret.password(email:password:)` saved as JSON, or a pasted key saved as itself. The module's client decodes it, signs in, and sends its own header with `Endpoint.headers`, using a `Connection` with an empty `apiKey` so `HTTPClient` sends no `X-Api-Key` (see `BeszelClient.send` and `BeszelSession`).
- `testConnection(baseURL:apiKey:context:)` receives the saved secret as `apiKey` either way.

**Reachability.** `ServiceKind.probe` is a `ProbeRule` (`Sources/Core/Networking/ProbeRule.swift`): the path that answers and what counts as an answer. The default is `.arrPing()` (`<base>/ping` with `{"status":"OK"}`); `probePrefix` still works (Bazarr: `.arrPing(prefix: "api/system")`). Beszel uses `ProbeRule(path: "api/health", expect: .healthCode200)`. The fallback-URL check and Test Connection use the kind's rule.

qBittorrent (username, password and a cookie) would need a third sign-in kind.

**Self-signed certificates.** `HTTPClient` and `HTTPProber` use `URLSession.foyer` by default, which trusts a certificate the user pinned in the server form (`CertificateTrustStore`, per host and port). A certificate error comes back as `APIError.untrustedCertificate(host:)`, and the form then offers **Trust This Certificate** with its SHA-256 fingerprint. Don't build your own `URLSession` for server calls, or pins won't apply.

## Step 4: The client

1. Define a `<Name>Servicing` protocol listing every server call the screens need, and a `<Name>Client` struct that implements it with an `HTTPClient` and a `Connection`. Copy `SonarrServicing` and `SonarrClient` in `Sources/SonarrCore/SonarrClient.swift`. Models and views depend on the protocol, so tests can fake it.
2. Every call is `async throws(APIError)`. Throw only `APIError` (`Sources/Core/Networking/APIError.swift`). Its `userMessage` is what the user sees. Map service-specific failures to the closest case; don't add free-form errors.
3. Describe each request as an `Endpoint` (`Sources/Core/Networking/Endpoint.swift`):
   - `.json` decodes a model.
   - `.raw` returns a `JSONValue`.
   - `.empty` is for replies with no body.
   Send it with `http.send(_:on:)`. Paths are relative to the base URL, so a URL base like `/sonarr` keeps working.
   A service whose writes take form fields instead of JSON (Bazarr) uses `Endpoint.form(_:_:_:timeout:)`, which sends an `application/x-www-form-urlencoded` body. `HTTPMethod` has `.patch`.
4. **Decoding is lenient.** A new value from the server must never break a whole list.
   - Enums the server owns conform to `LenientEnum` (`Sources/Core/JSON/LenientEnum.swift`) and have an `.unknown` case.
   - Optional fields are optional.
   - A missing or `null` array decodes as empty. `decodeArray(_:forKey:)` does this; it lives in `Sources/LibraryManagerCore/ManagerModels.swift`. A non-arr service either adds the same small helper to its own Core target or moves it to `Core`.
   - Dates go through `JSONDecoder.server` (`Sources/Core/JSON/ServerDecoding.swift`), which reads ISO 8601 with or without fractions. A service with another date format adds its own strategy. Don't change the shared one.
5. A model that the UI lists is `Identifiable`, `Hashable` and `Sendable`.

## Step 5: Writes keep what you don't model

When a server's `PUT` replaces the whole resource:
1. Fetch the resource as raw `JSONValue`.
2. Change only the keys you mean to change.
3. Send it back.

Fields the app doesn't know about (tags, settings added in a later server version) are never dropped. See `setSeriesMonitored` in `SonarrClient.swift` and `HTTPClient.patch` in `Sources/LibraryManagerCore/ManagerAPI.swift` (a non-arr service copies that small helper or moves it to `Core`). Adds work the same way, from the raw lookup result.

A test must prove that an unknown field survives the write. See `updateMonitoredPreservesUnknownFields` in `Tests/SonarrCoreTests/SonarrClientTests.swift`.

## Step 6: Feedback, loading and errors

- **Banners and haptics** go through `FeedbackCenter` (`Sources/SharedUI/FeedbackCenter.swift`), never your own alerts or toasts:
  - `feedback.run(_ working:success:_:)` for a single request.
  - `feedback.command(_:start:status:)` or `feedback.search(_:start:status:)` (`Sources/LibraryManagerUI/SearchFeedback+Run.swift`) for a server command you follow until it ends. These and `CommandTracker` live in the arr library targets. A service without arr-style commands starts its job with `feedback.run`. If it does need to follow a long job, move the tracker to `Core` rather than copying it.
  - `succeed`, `fail` and `tap` for the rest.
- **A sheet needs its own `.feedbackBanner()`**, because the root banner sits under sheets.
- **Anything negative shows an X.** That covers a failure, and also "nothing found" or "nothing grabbed": set `isFailure: true`, as `SearchFeedback.result` does for "No suitable release found".
- **A cancelled request isn't a failure.** Leaving a screen cancels its task. Check for `.cancelled` (or `Task.isCancelled`) and show nothing. Every model in this repo does this, and every model has a test for it, for example `cancelledReloadRestores` in `Tests/LibraryManagerCoreTests/MissingListTests.swift`.
- **Several servers.** Load with `MultiServerLoad.all` (lists) or `.each` (one request per server for a mass change) in `Sources/LibraryManagerCore/MultiServerLoad.swift`. **Each child task returns its own server with its answer.** Never match answers back to servers by index: in the optimised Release build that can mix servers up even when Debug tests pass. Show failing servers with `ServerFailuresBanner`, and a mass change's result with `BulkOutcome.message` ("Updated 10 series. Failed on Sonarr 4K: …", an X when any server failed). After a partial failure, keep only the picks on the servers that failed.
- **Empty states.** `LoadableView` shows the empty view for an empty list. A search with no hits shows `ContentUnavailableView.search`. A filter with no hits shows "No Matches" with `FilterEmptyText.description` ("No series match the Unmonitored filter.") and a Show All button. A blank screen is never right.
- **Loading.** Hold screen data in `Loadable<Value>` (`Sources/Core/Loadable.swift`) and show it with `LoadableView` (`Sources/SharedUI/LoadableView.swift`). A refresh keeps the previous value on screen. A failed refresh keeps it and shows an error line. Put `.refreshable` outside `LoadableView`, so empty lists can be pulled to refresh too.

## Step 7: Screens

Copy the patterns in `SonarrUI` and `RadarrUI`. Keep logic out of views: anything with a rule in it goes in a `@MainActor @Observable` model in `<Name>Core`, with tests. Examples:
- `SeriesLibraryModel`: list, filter, sort, select.
- `MissingList`: paging.
- `FileEditDraft`: form drafts.

- **List:** `List` with stable ids (`ServedID`), `.searchable`, and a Sort and Filter menu kept in `@AppStorage`. Show the server's name under the title only when more than one server is ticked. Offer List and Grid (see arr-shaped-services.md, "Library list and grid"). Tapping the Library tab while on a detail screen returns to the list (`\.libraryPopToRoot`). Tapping a row pushes a route value (for example `SeriesRoute(id:)`), with `.navigationDestination(for:)` on the list. Use a route type of your own when the destination needs different callbacks, as `MissingSeriesRoute` does. After an add, open the new item with `\.libraryPush` and the route its row uses.
- **Detail:** load in `.task`, `LoadableView` for the first load, sections for related data. Pass `onChange` and `onDelete` back to the list, so the list updates without a reload.
- **Actions:** buttons, toolbar items and long-press menus (`.contextMenu`). **Never swipe actions.**
- **Edit forms:** a draft type that knows its start values, has a Reset for each changed field, and sends only what changed. See `FileEditDraft` in `Sources/LibraryManagerCore/FileEdit.swift`. A swipe down mustn't throw away an edit.
- **Destructive actions** ask first with a `confirmationDialog` attached to the row or button that started them.
- **Bulk actions:** while selecting, the tab bar hides and a slim bottom toolbar shows an Edit menu and a red Delete (`BulkEditMenu` and `BulkDeleteButton` in `Sources/LibraryManagerUI/BulkEditViews.swift`); the top bar keeps Select All and Done. With several servers, changes that belong to one server (profile, root folder, tags) are offered only when every pick is on one server (`BulkServerSection`).
- **Paired buttons** (two side by side, or stacked) use the same control size and font. Never let only one of them shrink to fit (`minimumScaleFactor`). If the words don't fit side by side, stack the buttons at full width.
- **Images** come from the server (`PosterView`, `ImageLoader`). The only outside sources are music art Lidarr lacks (Apple Music and Deezer, by MusicBrainz ID, behind a switch) and Seerr's TMDB fallback when its image proxy has none.
- **Home cards:** a service with something worth a glance (Tracearr's Now Playing, qBittorrent's speeds) adds a card through `homeCards(for:context:)`, returning `HomeCard(id:title:systemImage:slot:content:)`. The id is namespaced by kind (`"tracearr.nowPlaying"`). The slot places it by default among the built-in cards: Upcoming 100, Recently Added 150, Downloading 200, Storage 300, Machines 400, Warnings 500, Quick Links 600, Status 700. Module cards sit in the gaps (Now Playing 50, Requests 150, Today 250, Indexers 550). The card loads its own data in `.task` (poll only while it's on screen), hides itself when there's nothing to show, and keeps its last answer if a load fails. Wrap its content in a `VStack`, not a `Group`, so `.task` still runs while it shows nothing. Register its reload with `\.homeRegisterRefresh` so pull to refresh reloads it, and report unreachable servers with `\.homeReportFailures` for Home's banner (`IndexersCard` in `ProwlarrUI` is the example). A card opens its screens with `card.opening { screen in … }` and `\.homePush(HomeRoute(card:screen:))`, never `NavigationLink(destination:)`, so tapping Home again pops them. The user can move or hide it in Edit Home, so don't rely on its position. Follow the "Home cards" section of `docs/ui/guidelines.md`.
- **Home top-bar buttons** (optional, default none): `homeActions(for:context:)` returns `HomeAction`s (`Sources/SharedUI/Home/HomeSupport.swift`), icon buttons before Home's More that push a `HomeRoute`. The route's card must be one of the module's own cards, whose `opening` resolver builds the screen; Home finds it even while the card hides itself. Seerr's Discover is the example (`Sources/SeerrUI/SeerrModule.swift`). Keep it to one button per module.
- **Activity switches** (optional, default none): `activitySegments(for:context:)` returns `ActivitySegment`s (`Sources/SharedUI/ActivitySegment.swift`) shown after Queue and History, by `order` (Prowlarr's Indexers 400). The id is namespaced (`"prowlarr.indexers"`); `content` receives the Activity switch to put as the list's first row; `toolbar` holds the items shown while it's chosen. Keep the title one short word so four switches fit.

## Step 8: Web UI links

Put the parts of the service's web UI that the app doesn't cover in `ServiceKind.webLinks`, as `WebLink(title:path:systemImage:)`. Settings shows them for each server. Paths are relative to the base URL (`Sources/Core/Instances/WebLink.swift`). `WebLink.media(_:slug:)` links one item to its page in the web UI.

## Step 9: Tests and CI

There is no Mac. GitHub Actions (`.github/workflows/build.yml`) builds and tests everything, and its result is the only one that counts.

1. **Test first, on CI.**
   - Write the failing tests and push.
   - Read the failure in the job log: `gh api repos/<owner>/<repo>/actions/jobs/<id>/logs`.
   - Confirm it fails for the right reason, then push the code.
   - A RED test for a type that doesn't exist yet fails at compile time and hides every other result. Add a stub returning a wrong value first, so the test target compiles and every RED shows as a behaviour failure.
2. **Client tests** use `StubURLProtocol` from `Tests/TestSupport`:
   - Give each test its own `uniqueHost()`.
   - Route requests with `StubURLProtocol.route(host:_:)`.
   - Load JSON fixtures with `fixture(_:in: .module)` from `Tests/<Name>CoreTests/Fixtures/`.
   - Read what was sent with `StubURLProtocol.lastBody(host:_:)`.
   - Fixtures are trimmed copies of real server replies. Include an odd record: a missing optional, an unknown enum value.
   - See `Tests/SonarrCoreTests/SonarrClientTests.swift`.
3. **Model tests** use an `actor Fake<Name>: <Name>Servicing` that records calls and can hold a call open, so races can be tested (see `Tests/SonarrCoreTests/FakeSonarr.swift`). Test these:
   - Cancelled loads.
   - A reload while a page is loading.
   - Failed writes keep the old state.
   - Unknown fields survive writes.
4. **Release build tests.** CI runs every package test in the optimised Release build, because the app ships optimised. Code that merges several servers must pass there.
5. UI code has no unit tests. The CI build checks it, and `python3 scripts/ui_check.py` checks it against the UI guidelines.
6. CI skips pushes that change only `docs/` or Markdown.

## House rules

- Plain names. No trailing "…" on buttons or menu items. A working banner's text may end with "…".
- No swipe actions. Buttons and long-press menus only.
- No floating bottom buttons: a sheet's action is its top-right verb, and Select mode's actions sit in a slim bottom toolbar.
- Anything negative shows an X.
- Status colours follow the service's own web UI.
- Lists always load fresh; only images are cached.
- Images come from the server, with the two exceptions in Step 7.
- One branch per piece of work, with a meaningful name. Fixes found while testing stay on that branch until it merges.

## Checklist

- [ ] Design written; endpoints checked against the service's source.
- [ ] `<Name>Core` (Linux-safe) and `<Name>UI` targets, `<Name>CoreTests` with fixtures.
- [ ] `ServiceKind` with a stable id, default port and web links.
- [ ] `<Name>Module` registered in `App/FoyerApp.swift` and `project.yml`.
- [ ] The service's place in the app is one of those under "Where a service shows up", or has its own design.
- [ ] Several ticked servers work: per-server identity, merged lists, a banner for failing servers, Release-build tests for the merge.
- [ ] `<Name>Servicing` protocol, client on `HTTPClient`, only `APIError` thrown.
- [ ] Lenient decoding: `LenientEnum`, optionals, empty arrays for missing keys.
- [ ] Writes use the raw-JSON round trip, with a test that an unknown field survives.
- [ ] Logic in tested `@Observable` models; cancellation isn't a failure.
- [ ] Banners through `FeedbackCenter`; sheets have `.feedbackBanner()`; negatives show an X.
- [ ] No swipe actions, no "…" on buttons, no floating bottom buttons, server images only.
- [ ] Empty lists, empty searches and empty filters each say so.
- [ ] RED seen on CI before GREEN; CI green; the UI check passes.
