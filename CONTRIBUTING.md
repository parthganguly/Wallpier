# Wallpier engineering workflow

Follow the [project operating instructions](AGENTS.md) for model assignments and decision authority.

1. Inspect the active integration head, installed source receipt, open issues and PRs, and local worktrees. While the RC1 import is in draft, its integration branch `codex/opus/rc1-import` is the base for cumulative changes. Preserve older and dirty worktrees.
2. Use a fresh `codex/` branch and isolated checkout. Define the reproducible problem and acceptance criteria. Use a draft PR against the active integration branch when remote writes are authorized.
3. Have Terra independently review and reproduce substantial changes on a clean checkout of the exact candidate. Route consequential engineering trade-offs to Opus. Record tests, actual render or performance evidence where applicable, hardware, toolchain, caveats, and the full source SHA. Changes to implementation require renewed acceptance.
4. Check hosted Intel and Apple silicon tests and the Release audit for the current head before rolling integration. Use the owner’s existing authorization where it applies. Keep automatic merging off.
5. Build the private universal package from a clean checkout of the accepted revision and record its source SHA, tree, and archive digest. Verify the extracted app before installing. Keep a recoverable previous app, then verify the installed signature and executable digest and compare settings, collections, and wallpaper state before and after. Keep test fixtures and evidence out of the shipped app.

## CI scope

The macOS matrix uses explicit `macos-15-intel` and `macos-15` labels. Record the actual Xcode version and architecture in every run. The project uses Swift 5 language mode and a macOS 12 deployment target; a newer SDK build does not establish macOS 12 runtime compatibility.

`Scripts/ci-core-tests.txt` is a reviewed allowlist of deterministic state, provider, file-retention, geometry/options, and mocked rotation tests. Tests use generated images, isolated storage, fake networking and a recording wallpaper service. Keep capture environment variables unset. Changes to the list require review; a green allowlist is not a pass of the entire test target.

The full `WallpierTests` target contains activation, key-window, menu and keyboard-dispatch checks. The `WallpierUITests` target currently contains launch/performance/screenshot templates. Neither is a required hosted-runner proof of interactive behavior. The full suite and capture helpers are retained in source for local acceptance.

The Release job builds the private test package and inspects its actual signature, entitlement, architecture slices and coverage markers. It never publishes a ZIP or release. A passing signature verification alone does not prove safe Release entitlements.

## Local acceptance

The Intel Ventura / Xcode 15.2 baseline remains local. Check actual Fit/Fill/Center rendering, Undo/relaunch after a controlled cache purge, multi-display unplug/reconnect, Spaces, sleep/wake, real elapsed rotation, keyboard/menu focus, accessibility, light/dark contrast and minimum-window layout on appropriate physical Macs. Record any missing hardware or OS coverage. Apple Silicon runtime and macOS 12 runtime claims require their own devices/OS environments.

Run wallpaper-changing checks only with the owner's authorization, isolated fixtures and a documented restoration procedure. Never make the owner's desktop a self-hosted runner. Signing/notarization credentials belong in approved secret storage; they are unnecessary for the initial build/test pipeline.
