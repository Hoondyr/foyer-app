<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Foyer app icon: a teal pixel-art armchair">
</p>

<h1 align="center">Foyer</h1>

<p align="center">A native iOS app for your self-hosted media server.</p>

> [!IMPORTANT]
> **This code in this project was made entirely with AI.** It was made for a personal need, but I decided to share it in case someone else found it useful.

A fast, native SwiftUI app for managing a self-hosted media server from an iPhone or iPad. It talks to Sonarr, Radarr, Lidarr, Bazarr, Prowlarr, Seerr and Tracearr for your media, and to Beszel, Portainer and SSH for the machines they run on. Each service is a separate module, so more can be added.

Requires **iOS 27** or later. Foyer is a personal project and is not affiliated with any of the services it connects to.

## Features

**Home**
- One page of cards: Upcoming, Recently Added, Downloading, Storage, Machines, Warnings, Quick Links and a service status board, plus cards from modules (Now Playing and Today from Tracearr, Requests from Seerr, Indexers from Prowlarr). Cards can be reordered and hidden.
- *arr health warnings that open the page where each is fixed, and Quick Links (bookmark tiles with site icons).

**Library**
- Sonarr, Radarr and Lidarr in one Library tab with a switch between shows, movies and music, as a list or a poster grid.
- As many servers of each service as you like, each with a main and a fallback address (for example LAN and remote). Several servers of one kind can be shown merged. API keys and passwords live in the Keychain.
- Search, filters and sorting, plus a mass editor for monitoring, quality profiles, tags and root folders.
- Detail screens for series, seasons, episodes, movies, artists and albums: file status, monitored toggles, live download progress, editing, rename, refresh and scan.
- Files: file details, edit and delete, and manual import from a download folder.
- Automatic and interactive search, Missing lists, and adding new titles with quality profile and root folder pickers.
- Bazarr subtitles inside the series and movie screens.

**Calendar and Activity**
- A calendar of upcoming episodes, movies and albums across all servers.
- Activity shows every download queue, refreshed every 5 seconds, History with mark as failed, and Prowlarr's indexers.

**Requests and streams**
- Seerr: pending requests with approve and decline, Discover, and requesting movies and seasons (including 4K).
- Tracearr: what's playing now, today's numbers, history, stats, users and rule violations, with Stop Stream.
- Prowlarr: indexer health, test, enable and disable, search across indexers and grab, history, stats and app sync.

**Machines**
- Beszel machines with CPU, memory, disk, network, temperatures, fans, batteries, containers and alerts.
- Portainer containers, stacks, images, volumes and networks, with logs, a container console, start, stop and restart, a stack editor and image update checks.
- SSH: a terminal with a key bar, tmux sessions, live CPU, RAM and temperature, Processes, System Updates, Systemd, System Logs, Cron Jobs, Authorized Keys, Reboot and Shut Down.
- Snippets: saved commands per host, runnable from the app or from iOS Shortcuts and Siri.

**Notifications**
- Downloads started, imported or failed, health warnings, machines going offline or coming back, new Seerr requests and Tracearr rule violations, each with its own switch. Foyer checks while it runs and during background refresh.

## Installing

### From the AltStore source

1. In AltStore, open **Sources**, tap **+**, and add:
   `https://raw.githubusercontent.com/Hoondyr/foyer-app/main/altstore/source.json`
2. Open **Foyer** in the source and tap **Free** to install it. AltStore offers each new release as an update.

AltStore signs the app with your Apple ID. Free accounts need a refresh every 7 days, which AltStore does in the background.

### From a build

Every push builds an unsigned IPA on GitHub Actions. Each release is also on the Releases page.

1. Open the repository's **Actions** tab and pick the latest green **Build** run.
2. Download the **Foyer-ipa** artifact at the bottom of the run page, and unzip it. Inside is `Foyer.ipa`.
3. Copy `Foyer.ipa` to your iPhone or iPad (Files, AirDrop, or iCloud Drive).
4. In AltStore, open **My Apps**, tap **+**, and pick `Foyer.ipa`.

## Releases

Pushing a tag like `v1.2.0` builds the app with version 1.2.0 and the run number as its build number. When the tests pass, it publishes the IPA on the Releases page and adds the version to `altstore/source.json` with `scripts/update-altstore-source.py`, which commits it to `main`.

## Building

There is no Mac in the loop. The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) on CI, so `Foyer.xcodeproj` is not committed. The workflow is `.github/workflows/build.yml`:

- **Test** runs the `Modules` package tests and the app tests on an iOS simulator.
- **Unsigned IPA** builds with `CODE_SIGNING_ALLOWED=NO`, zips `Payload/Foyer.app` into `Foyer.ipa`, checks it with `scripts/verify-ipa.sh`, and uploads it.

To build it yourself on a Mac with Xcode 27, run `xcodegen generate` and open `Foyer.xcodeproj`. Change `bundleIdPrefix` in `project.yml` if you sign it with your own team.

## Code layout

- `App/` is the thin app target. It only wires modules together.
- `Packages/Modules/` holds all the code. `*Core` targets (Foundation only) hold networking, models and logic. `*UI` targets hold the SwiftUI screens. `LibraryManagerCore` and `LibraryManagerUI` hold what the *arr services share.

## Adding a service

Each service is a `XCore` and `XUI` pair of targets in `Packages/Modules/Package.swift`, with a type conforming to `ServiceModule`, registered in one line in `App/FoyerApp.swift`. The full guides are:

- [Adding a service](docs/modules/adding-a-service.md), the general module framework.
- [Arr-shaped services](docs/modules/arr-shaped-services.md), for services with the Sonarr/Radarr API shape such as Prowlarr or Readarr.

## License

[MIT](LICENSE)

The app icon is a pixel-art armchair from the Pixor library, released under CC0.
