# Foyer — working rules

- Foyer is a native SwiftUI app (Swift 6, iOS 27) for managing a self-hosted media server. `README.md` describes the features and the code layout.
- Releases: a `v1.2.0` tag publishes the IPA on GitHub Releases and adds it to the AltStore source (`altstore/source.json`). Change the app's details in that file, never its `versions`, which the release job writes.
- Builds and tests run on GitHub Actions (`.github/workflows/build.yml`), which is the authority for both. Put `[skip tests]` in a commit message to skip the Test job and still get the IPA, for a quick build of a small visual tweak.
- Tests come first: write the failing test, see it fail on CI for the right reason, then write the code.
- No third-party Swift dependencies, except the SSH library (Citadel and its SwiftNIO stack) and SwiftTerm for the terminal screen. Both are pinned to exact versions in `Packages/Modules/Package.swift`.
- Adding a service: follow `docs/modules/adding-a-service.md`, plus `docs/modules/arr-shaped-services.md` for services shaped like Sonarr and Radarr (Lidarr, Readarr, Prowlarr).
- UI: every UI addition or change follows `docs/ui/guidelines.md`. Run `python3 scripts/ui_check.py` before sharing a build with UI changes and fix its errors. A new UI rule goes into the guide in the same commit.
- One branch per piece of work (a feature, or a round of related fixes), with a meaningful name such as `feat/history` or `fix/library-flicker`. Fixes found while testing stay on that branch until it merges.
- CI time: a push waits for the running build on its branch instead of cancelling it. Batch commits into one push, don't push to a branch while its build runs, never cancel or re-run a build that is nearly done, and check for a running build on main before merging into it.
- The repository is public: no session links, personal details or real addresses in commits, code, tests or docs. Test fixtures use made-up addresses.
