# Foyer UI guidelines

Every new screen, and every change to an existing one, follows this file. A new UI rule is added here in the same change that introduces it.

The app should feel like Apple made it. So the first rule is: **use the system component with its default look, and only style it when this file says so.** Every other rule picks one answer where several would work.

## 1. Navigation bars and toolbars

- Tab roots (Home, Library, Calendar, Activity, Settings) have a large title. Every pushed screen and every sheet uses `.navigationBarTitleDisplayMode(.inline)`.
- Detail screens for series, movies, artists and albums show no title in the bar (the header shows it). Keep the empty `.principal` item so the back button's long-press history still names the screen.
- Toolbar buttons are **icons only**, written as `Button("Name", systemImage: "…")` or `Label("Name", systemImage: "…")` so VoiceOver reads the name. Never a bare `Image(systemName:)` in a toolbar.
- **Order, leading side:** server tick menu (`ServerTickMenu`) when there are several servers, then the Missing / Lists button on library tabs.
- **Order, trailing side** (`.primaryAction`, left to right): the screen's main action (Monitor toggle, + Add), then Select, then Sort and Filter, then **More** last.
- **At most three trailing items.** Anything more goes into More.
- **More menu:** `Menu("More", systemImage: "ellipsis")`. Always named "More", never "Actions". It uses `ellipsis`, not `ellipsis.circle`, because the bar's glass already draws the circle.
- **Filter icon:** `line.3.horizontal.decrease.circle`, and the `.fill` variant while a filter other than All is on.
- **Select mode:** the Select button is `checkmark.circle`. While selecting, the top bar's trailing side holds only Select All / Deselect All then Done (both text, side by side; the back button stays), and the subtitle reads "N selected". The tab bar hides, and a slim system bottom toolbar (`.bottomBar`) shows Edit (`pencil`, a menu when there are several edits) on the left and a red Delete (`trash`) on the right, as in Photos (`BulkEditMenu`, `BulkDeleteButton`). Edit and Delete sit at the bottom so the top bar keeps room for the title.
- `.bottomBar` toolbars are only for Select mode. No floating bottom buttons; a sheet's action is its top-right verb.
- **One way to push per stack:** a screen whose rows push route values (`NavigationLink(value:)`) opens everything else through the stack's path too (`\.libraryPush` in the Library), never with `.navigationDestination(item:)`. Mixing them opens the next screen behind the current one.

## 2. Sheets

A sheet's top bar has one button on each side at most.

| Sheet kind | Leading (`.cancellationAction`) | Trailing (`.confirmationAction`) |
|---|---|---|
| Edit or create (changes are lost if you leave) | Cancel | Save / Add / Apply / Deploy (the verb of the change). A delete sheet's verb is a red Delete (`role: .destructive`, `.tint(.red)`). |
| Read-only or browse (nothing to lose) | nothing | Done |
| Action sheet (a list you pick from, then one action runs: Manual Import, its folder sheet, Rename Files) | Cancel | More (`ellipsis`) for options and selection, then the action's verb (Import). When there are two ways to run it, the verb is a `Menu` of both (the folder sheet's Import: Interactive Import, Import Automatically). The verb shows a spinner while it starts, and any "are you sure" hangs on it. |
| Edit sheet with unsaved changes | Cancel asks first ("Discard Changes" / "Keep Editing") and `.interactiveDismissDisabled()` | as above |

**Look of these buttons:** **Cancel is an X icon** in every sheet: `Button("Cancel", systemImage: "xmark", role: .cancel)` in `.cancellationAction`, so VoiceOver still says "Cancel". The confirm button stays a **word** (Save, Add, Apply, Deploy, Generate), because the word says what will happen. Done on read-only sheets stays the word "Done".

Also:
- "Done" only dismisses. "Close" is not used. A Done button always sits trailing.
- The confirm button is disabled until the form is valid, and ignores a second tap while the change is sent.
- A sheet adds its own `.feedbackBanner()`.

## 3. Buttons

Use this table to choose a button's style. If the case isn't listed, use the system default (no `.buttonStyle`).

| Where | Style | Size | Notes |
|---|---|---|---|
| Toolbar | system default | system | icon only (section 1) |
| Empty or error state action (`ContentUnavailableView` actions) | `.borderedProminent` | regular | one button; "Try Again" |
| Inline action inside a list row or card (Manual Import on a queue row, a row's Search) | icon + text: `.bordered`, `.controlSize(.small)`; icon only: `.borderless`, `.labelStyle(.iconOnly)`, `.font(.title3)` | small / title3 | never `.large` in a row |
| Grab button on a release card | `.borderedProminent`, `.large`, full width | | the one exception: the card *is* the action |
| A whole row or tile that is tappable | `.buttonStyle(.plain)` | | |
| Form rows (Trust and Connect, Accept New Key) | system default in a `Section` | | destructive ones get `role: .destructive` |

- **Paired buttons** use the same style family, control size and font. Never let one shrink to fit. If the words don't fit side by side, stack them full width.
- **Icon-only buttons** are at least 44×44 points to tap. Keep a `Label` or title for VoiceOver.
- **Destructive** buttons get `role: .destructive` and ask first with a `confirmationDialog` attached to the button or row that started them.
- **Red is the only accent besides the app tint.** Don't tint buttons other colours (the rejected release card's grey is the one exception).
- No swipe actions, anywhere.

## 4. Menus and long-press menus

- Every item has an icon from the icon list (section 6).
- Order: the main actions (Search, Interactive Search), then edit and monitor, then open and copy, then **destructive last, in its own `Section` or after a `Divider()`**.
- A menu that picks a value uses a `Picker` inside the `Menu`, so the current value shows a checkmark.
- Long-press menus on rows repeat the row's buttons, plus Copy actions.

## 5. Words

- **Title Case** for buttons, menu items, toolbar names, section headers and screen titles ("Search Season", "Interactive Search"). Sentence case for descriptions, footers and messages. A name its makers write in lower case keeps it ("New tmux Session"); `scripts/ui_check.py` lists these in `LOWERCASE_NAMES`.
- No trailing "…" on buttons or menu items. Working banners keep their "…" ("Searching Dune…").
- Retrying is always **"Try Again"** (not "Retry").
- Load errors are **"Couldn't Load"** (or "Couldn't Load <Thing>"). Use "Can't" only for something that can't happen at all ("Can't Open <server>" when the server is unreachable stays).
- Empty lists: "No <Things>" as the title (`ContentUnavailableView`), with a one-line description if it helps.
- The same action has the same name everywhere: "Remove" for taking something off a server list or queue, "Delete" for deleting files, series, movies, stacks or keys.

## 6. Icons (SF Symbols)

One symbol per action. Use these, and add new ones here when you add an action.

| Action / meaning | Symbol |
|---|---|
| Add, New | `plus` |
| More | `ellipsis` |
| Sort and Filter, Filter, Options | `line.3.horizontal.decrease.circle` (`.fill` when on) |
| Select | `checkmark.circle` |
| Select All / None (in menus) | `checkmark.circle` / `circle` |
| Search | `magnifyingglass` |
| Interactive Search, Manual Search | `list.bullet.rectangle` |
| Missing, Lists | `exclamationmark.magnifyingglass` |
| Manual Import | `tray.and.arrow.down` |
| Hardlink/Copy Files / Move Files (import mode) | `link` / `arrow.right` |
| Import Automatically | `wand.and.sparkles` |
| Refresh & Scan, Check Again, Reconnect | `arrow.clockwise` |
| Restart, Redeploy, Recreate, Pull and Redeploy | `arrow.triangle.2.circlepath` |
| Edit (one item or many) | `pencil` |
| Rename Files | `pencil.and.list.clipboard` |
| Delete, Remove | `trash` |
| Remove a field or row inside a form | `minus.circle.fill` (red) |
| Copy anything | `doc.on.doc` |
| Files | `folder` |
| Monitor / Unmonitor | `bookmark` / `bookmark.slash` (`bookmark.fill` for the on state of a toggle) |
| History | `clock.arrow.circlepath` |
| Open in a browser / web UI | `safari` |
| Share | `square.and.arrow.up` |
| Start / Stop / Pause / Resume | `play.fill` / `stop.fill` / `pause.fill` / `play.fill` |
| Download, Pull image, Update | `arrow.down.circle` |
| Load error | `exclamationmark.triangle` |
| Warning in a row or banner | `exclamationmark.triangle.fill` (orange) |
| Failure, disconnected | `xmark.octagon.fill` (red) |
| Connected, success | `checkmark.circle.fill` (green) |
| In progress (connecting) | a `ProgressView`, never an icon |
| Text Size (terminal) | `textformat.size` |
| Leave Without Closing (terminal) | `arrow.uturn.backward` |
| New Terminal (a new terminal session) | `plus` |
| Paste a Public Key, Paste | `doc.on.clipboard` |
| Rename tmux Session | `pencil` |
| Tools (server tools tile) | `wrench.and.screwdriver` |
| Processes | `cpu` |
| System Updates, Upgrade All | `arrow.down.circle` |
| Kill / Force Kill (a process) | `xmark.circle` / `bolt.circle` |
| Reboot / Shut Down (a machine) | `restart` / `power` |
| tmux, a tmux session | `rectangle.split.3x1` |
| New tmux Session (terminal's More menu; `plus` in the tmux list's toolbar) | `plus.rectangle.on.rectangle` |
| Close tmux Session | `xmark.circle` |
| Authorized Keys, a Foyer key | `key` (the "Foyer: name" badge `key.fill`) |
| Cron Jobs | `clock.badge` |
| Systemd, System Units | `gearshape.2` |
| Home (tab) | `house` |
| Recently Added (Edit Home row) | `sparkles.rectangle.stack` |
| Edit Home, Edit Tiles | `square.grid.2x2` |
| Gauges (one-machine card's long-press), Show Tiles | `gauge.with.dots.needle.33percent`, `square.grid.3x2` |
| Storage, a drive (Storage card's long-press switches) | `internaldrive` |
| Linked Machines (Settings), the hero card's network and container line | `link`, `network`, `shippingbox` |
| User Units | `person` |
| System Logs | `doc.text.magnifyingglass` |
| Journal Logs | `list.bullet.rectangle` |
| Unit File | `doc.plaintext` |
| Follow / Stop Following (live logs) | `play.circle` / `pause.circle` |
| Start / Stop / Restart / Reload (a unit) | `play.fill` / `stop.fill` / `arrow.clockwise` / `arrow.triangle.2.circlepath` |
| Enable / Disable / Mask / Unmask (a unit) | `checkmark.circle` / `circle.slash` / `eye.slash` / `eye` |
| Media (Tracearr tile, Now Playing in Edit Home) | `play.tv` |
| Notifications (Settings) | `bell` |
| Today (Tracearr's Edit Home row) | `chart.bar` |
| Stats period (Tracearr's Stats tab) | `calendar.badge.clock` |
| A user (Tracearr's stream and play screens) | `person.crop.circle` |
| Rename Library (Tracearr's Stats) | `pencil` |
| Stop Stream (asks in a sheet with an optional message to the viewer) | `stop.fill` |
| Nothing Playing (empty Streams) / No Violations | `play.slash` / `checkmark.shield` |
| Snippets (tile, empty state) | `chevron.left.forwardslash.chevron.right` |
| Show Output (run a snippet into the output sheet) / Run in Terminal | `text.alignleft` / `terminal` |
| Pick from existing values next to a text field (a snippet's group) | `list.bullet`, icon-only `Menu` |
| Prowlarr, Indexers (Home card, web link) | `magnifyingglass.circle` |
| Test, Test All Indexers | `testtube.2` |
| Sync App Indexers | `arrow.triangle.2.circlepath` |
| Enable / Disable (an indexer) | `checkmark.circle` / `circle.slash` |
| Grab (a search result) | `arrow.down.circle` |
| Seerr: Requests (Home card, web link) / Discover (Home top bar) | `tray.full` / `sparkle.magnifyingglass` |
| Approve / Decline (a request) | `checkmark.circle` / `xmark.circle` (Decline tinted red) |
| Request / Request in 4K | `plus` / `4k.tv` |
| Show in Radarr / Show in Sonarr (Foyer's own screen, not the web UI) | `film` / `tv` |
| Stats | `chart.bar` |
| Apps (Prowlarr's synced apps) | `square.stack.3d.up` |
| History kinds (Prowlarr): grab, query, RSS, auth, info | `arrow.down.circle`, `magnifyingglass`, `dot.radiowaves.up.forward`, `key`, `info.circle` |

A tile can ask before it opens: the Terminal tile shows a short sheet (Open, tmux, New Terminal, New tmux Session) only when there is something to choose between, and otherwise opens straight away (`MachineTile.chooser`). Open terminals are called "Terminal 1", "Terminal 2" everywhere (the picker, the terminal's More menu, the tile's Close Sessions menu). A terminal opened from Shortcuts (Open Snippet in Foyer) covers the whole screen over whatever tab is showing, in its own navigation stack, with the terminal's usual Back and More; Back closes it and the session. No extra Done button.

## 7. Type

Use text styles, never fixed point sizes, so Dynamic Type works.

| Role | Style |
|---|---|
| Row title | `.body` (default) or `.headline` for a card title |
| Row second line, metadata | `.subheadline`, `.secondary` |
| Small details, footers, chips | `.footnote` (`.caption` only for chips and badges) |
| Numbers that update (progress, sizes, speeds) | add `.monospacedDigit()` |
| Paths, hashes, fingerprints, logs | `.monospaced()` on the matching style |
| Big numbers in cards | `.title2.bold()` |
| Section headers | the system `Section("…")` header, never a custom font |

Weights: `.semibold` for emphasis. Don't use `.medium` or `.bold()` except as listed.

## 8. Spacing, shapes and sizes

- **Spacing steps:** 2, 4, 8, 12, 16, 24. Don't use 1, 3, 5, 6, 10, 14 or 18. Inside a row: `VStack(spacing: 2)` between a title and its lines, `HStack(spacing: 12)` between an image or icon and the text.
- **Screen edges:** `.padding(.horizontal)` (the system margin), not a number.
- **Cards:** `.foyerCard()` (the secondary background, 16-point continuous corners) after `.padding()` (16) for cards, or `.padding(12)` for small grid tiles.
- **Corner radii:** cards 16, artwork and backdrops 12, posters 6, site icons 14. All `.continuous`.
- **Status dots:** 8×8 everywhere.
- **Leading icon column in rows:** `frame(width: 28)`.
- **Lists:** `.insetGrouped` for settings, forms and detail screens; `.plain` for long lists of media, queue, history, logs and Manual Import's files.

## 9. Colour

- The app tint for actions. Red for destructive and failures. Orange for warnings. Green for up, done and success. Purple for downloading. Grey for unmonitored and inactive.
- Status colours copy Sonarr, Radarr and the other web UIs where they have one.
- Use semantic colours (`.secondary`, `.background.secondary`), never fixed greys.

## 10. Loading, empty and error states

- First load: `LoadableView` (centred spinner). A refresh keeps the old content on screen.
- Load failed with nothing to show: `ContentUnavailableView` with "Couldn't Load", `exclamationmark.triangle`, the error text, and a "Try Again" `.borderedProminent` button.
- Load failed with content on screen, or one server of several failed: the banner, not a full-screen view.
- Paging failed: a row at the end with the error in `.footnote` `.secondary` and a `.borderless` "Try Again".
- Empty list, empty search and empty filter each say so (see `docs/modules/adding-a-service.md`, Step 6).
- Results of actions go through `FeedbackCenter` (banner and haptic), never an alert. Alerts are only for "OK"-style information the user must read.

## 11. Screens drawn in UIKit

The terminal screen draws its key bar in UIKit. The same rules apply: keys share one height and one corner style, keys of the same kind (letters, arrows) share one width, and the bar's buttons match the size of the system keyboard's keys. Esc and Ctrl are 32 points wide, every symbol key (Tab, arrows, | ~ / -, Hide Keyboard) 26 points, 4 points apart, with 14 pt medium text, so the whole bar fits an iPhone's width. Those widths are the minimum: the keys grow together, keeping those proportions, until the bar fills the screen's width (no empty space at the right), up to 1.6 times.

## 12. Before you ship a UI change

Run `python3 scripts/ui_check.py` (the files changed on this branch) or `python3 scripts/ui_check.py --all`. It checks the rules above that can be read from the code and prints each mismatch with its file and line. Errors are fixed before a build is shared; warnings (spacing, padding, alerts) are fixed in lines you touch. Then go through the screen by eye for what the script can't see: toolbar order, sheet button placement, paired buttons, and row button sizes.

## Home cards

Home is a stack of cards, 24 points apart, each with a `.headline` title row (`HomeSectionHeader`), and a borderless "See All" on the right when the card has a full screen in another tab. Rows inside a card sit in one `.foyerCard()` with dividers, as the status board does. A card with nothing to show hides itself, and failing servers show once in the `ServerFailuresBanner` at the top. Cards are reordered and hidden in the Edit Home sheet (More, `ellipsis`), which works like Edit Tiles. A card's own settings live in its long-press menu, not in More: Storage's long-press holds a switch per drive, and a machine card's long-press holds its shortcuts, Edit Tiles and, last, Reboot and Shut Down (which ask first).

A module can add an icon button to Home's top bar, before More (`ServiceModule.homeActions`); Seerr's Discover is the one there.

Tapping a warning on Home opens the app's own screen for it when its module has one (`ServiceModule.warningRoute`: Prowlarr's indexer and app warnings); otherwise it opens the web UI's fix page, which the warning's long-press always offers.

### Machines

With one machine, its card is the larger `MachineHeroCard`, kept short:

- One footnote line of facts: uptime and OS only. The joined Portainer and SSH lines stay on the machine screen.
- Four system gauges (`Gauge`, `.accessoryCircularCapacity`, value in `.caption` semibold, label in `.caption2`, green under 65, orange under 85, red above).
- One footnote row with network down and up (↓ ↑) and the container count ("21 of 23 containers running", red when any are unhealthy or failed; two lines only when one row doesn't fit).
- The first four tiles as small shortcuts: icon and title, centred, no badge, with the same long-press menu as on the machine screen.

The card's long-press adds Gauges (up to four of CPU, Memory, Temp, Load and each drive; a drive gauge uses Storage's levels, orange from 80%, red from 90%) and a Show Tiles switch. Which Portainer environment joins a Beszel machine is set in Settings > Linked Machines, not on the card.

### Upcoming and Recently Added

Both are poster rows built from the shared `HomePosterTile`. Recently Added's day line looks back: Today, Yesterday, the weekday within the week, then month and day. Upcoming's day line is Today, Tomorrow, the weekday within a week, then month and day with no weekday ("Dec 26").

### Tracearr

Tracearr adds two module cards. Now Playing (slot 50) shows up to three stream rows and only while something plays; its loading runs in a `HomeCard.driver` behind the stack, so the card can hide without leaving a gap. Today (slot 250) shows four numbers in a row, `.title2.bold()` over a `.footnote` label, with Alerts orange above zero. Both have See All, which opens the Media screen. The Media screen also opens from the Media tile.

- Stream rows show the poster, the title, the episode or album line, the user · Paused · Direct Play, Direct Stream or Transcode, and a progress bar with the time left.
- A violation's severity is an 8-point dot: red high, orange warning, grey low.
- The Media screen's Stats tab is a plain list of sections (Playback, Plays, By Hour, By Weekday, Platforms, Libraries, Most Watched Movies, Most Watched Shows), with the period (Week, Month, Year) in a toolbar menu at `.primaryAction`. Charts are Swift Charts bars in the tint colour; the playback bar uses green for direct play, blue for direct stream, orange for transcode and yellow for audio transcode, with a dot legend. A section that fails shows its error and a borderless Try Again in its place, like a paging error; an empty one says so in `.subheadline` secondary text.
- The user on a stream or play screen is a row (`person.crop.circle`) that opens their screen: plays and watch time for the last 7 days, 30 days and all time, top genres, and their plays. Stats ends with People, everyone in Tracearr, each opening their screen.
- Most Watched rows show the poster (44 points wide, as stream rows) through Tracearr's image proxy.
- A library's long-press holds Rename (`pencil`), a medium sheet with Cancel X and Save, since Tracearr's API sends no library names.
- History starts with a footnote that plays show once they've run 2 minutes, then what's playing now.

### Prowlarr

Prowlarr's Indexers card shows "N of M working" in `.title2.bold()` and up to three failing indexers, each with a red `xmark.octagon.fill`. The whole card opens the Prowlarr screen, and a borderless Search in its header (where other cards put See All) opens the search straight away, because the search lives in no other tab.

### Seerr

Seerr's Requests card shows up to three pending requests in one `.foyerCard()`. Each is a row with a 44-point poster (6-point corners), the title (a small "4K" chip when asked in 4K), a footnote line (Movie or the seasons, who asked, how long ago), and two icon buttons on the right: Decline (`xmark.circle`, red) then Approve (`checkmark.circle`, app tint), both `.rowIconButton()` and off while that request is being sent. A footnote row says "and N more waiting". The card hides when nothing is pending. Request status colours copy Seerr's web UI: yellow Pending, purple Processing or Requested, green Available, red Declined, Failed or Blocklisted.

Discover is a grid of posters like the Library grid, each with a small status badge on its top-right corner (green tick available, coloured clock otherwise).

Seerr's title screen uses the movie detail screen's header (backdrop with gradient, 96-point poster, name and facts in white over it, no name in the top bar) with the status as a small coloured capsule. Request sits on the page under the header, not in the top bar: a full-width `.glassProminent` `.controlSize(.large)` button. Its icon and word are centred together (an explicit `HStack`, not a `Label`, which leaves room for the icon and pushes the word off centre). Request and Request in 4K (when Seerr has a 4K server) sit side by side at equal width when both fit, stacked otherwise. Under them a Scores card (`.foyerCard()`, each score `.title3.bold()` over a `.footnote` label, like Home's Today card) shows TMDB, Rotten Tomatoes Critics and Audience, and IMDb; then the tagline (`.subheadline` italic, secondary) and the overview (four lines, tap to expand). Below: Seasons (TV), Details as `LabeledContent` rows (a row with no value is left out; Watch Trailer is a plain `play.rectangle` button row there), Cast as a sideways row of 64-point round photos with name and character, and Requests (who, seasons, when, status in its colour).

## Activity switches

Activity's switch holds Queue and History, then any module switches (Prowlarr's Indexers), each one short word. A module switch's list puts the switch as its first row like the built-in ones, and its toolbar items sit at `.primaryAction` where History's Filter sits.

## Notifications

Settings › Notifications is a plain list: one section with a `Toggle` per kind (title, and a `.footnote` secondary line when the title needs one), and a sentence-case footer saying when Foyer checks. Notifications found in one check for the same series, movie or artist are one notification ("5 imported · S01E01, S01E02, S01E03 and 2 more"), and iOS stacks a series' notifications together.
