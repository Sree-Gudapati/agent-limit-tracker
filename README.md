# Gauge

Gauge is a native macOS menu bar app that displays remaining AI usage quota and window reset times for **Claude Code** and **Antigravity** at a glance, without consuming tokens or API billing. It invokes each tool's built-in local quota command in the background every 5 minutes (and refreshes on system wake or when reopening the panel after 60 seconds), degrades cleanly when a provider fails while keeping the last good snapshot for reference, and sends macOS notifications when a bucket drops across the 25% or 10% thresholds.

## Requirements

- macOS 14.0+
- Swift 6 toolchain (no third-party dependencies)
- Installed `claude` and/or `agy` CLI binaries

## Building & Running

### App bundle (recommended)

Build, assemble, and ad-hoc sign `Gauge.app` in the repository root:

```bash
bash Scripts/bundle.sh
open ./Gauge.app
```

Running the bundled `.app` via `open` gives Gauge a proper `CFBundleIdentifier` (`com.gauge.app`) and `LSUIElement = true` (menu bar only, no Dock icon), which are required for `UNUserNotificationCenter` and `SMAppService` login-item support.

### Development build & tests

```bash
swift build
swift test
```

> **Note:** `swift run GaugeApp` works for UI iteration, but skips `UNUserNotificationCenter` and `SMAppService.mainApp` registration because an unbundled binary has no `.app` bundle or `CFBundleIdentifier`.

## Binary Resolution (LaunchServices `PATH`)

macOS apps launched via Finder or LaunchServices do not inherit your shell `PATH`. `BinaryResolver` (`Sources/GaugeCore/Process/BinaryResolver.swift`) avoids bare-`PATH` failures by checking, in order:

1. `UserDefaults` overrides (`claudeBinaryOverride` / `agyBinaryOverride`)
2. Known install paths (`~/.gemini/bin/agy`, `~/.local/bin/claude`, `~/.claude/local/claude`)
3. Standard directories (`/usr/local/bin`, `/opt/homebrew/bin`)
4. Any directories present in the process `PATH`

## Settings & Persistence

> **Current UI status:** `SettingsView` (`Sources/GaugeApp/Views/SettingsView.swift`) exposes a launch-at-login toggle and a read-only notification-authorization status row. Binary path overrides, poll interval, and severity thresholds have no in-app UI yet — see below.

### `UserDefaults` (`com.gauge.app`)

Currently read/written by `GaugeApp.swift`:

- `claudeBinaryOverride` (`String`) — optional explicit path to the `claude` CLI binary (wired in `AppRuntime.makeResolver`).
- `agyBinaryOverride` (`String`) — optional explicit path to the `agy` CLI binary (wired in `AppRuntime.makeResolver`).
- `launchAtLogin` (`Bool`) — toggles `SMAppService.mainApp` registration via `LoginItemManager.sync(with:)` at launch, and is now editable via the toggle in `SettingsView`.
- `hasRequestedNotificationAuth` (`Bool`) — tracks whether first-launch notification permission has been requested.

Example override via `defaults`:

```bash
defaults write com.gauge.app claudeBinaryOverride /path/to/claude
defaults write com.gauge.app agyBinaryOverride /path/to/agy
```

### Not yet configurable via `UserDefaults` or `SettingsView`

The following planned settings are currently fixed in code (or system-managed) and do not yet have `UserDefaults` keys or `SettingsView` controls:

- **Poll interval** — fixed at 300 seconds (`AppRuntime.pollInterval` in `Sources/GaugeApp/GaugeApp.swift`).
- **Severity & notification thresholds** — fixed at `0.25` (warning) and `0.10` (critical) (`Severity` in `Sources/GaugeCore/Models/Bucket.swift`).
- **Notifications on/off** — authorization is requested once on first launch; delivery is controlled via macOS System Settings (`UNUserNotificationCenter`).

### Application Support files

Persisted under `~/Library/Application Support/com.gauge.app/` (or `~/Library/Application Support/Gauge/` when unbundled):

- `usage-cache.json` — last-good `ProviderUsage` snapshot per provider.
- `samples.json` — rolling 7-day append log of `(timestamp, providerID, bucketID, remainingFraction)` samples.
- `fired-notifications.json` — deduplication keys for threshold notifications already delivered in the current reset window.

## Adding a Provider

1. **Conform to `UsageAdapter`** in `Sources/GaugeCore/Adapters/` (see `Sources/GaugeCore/Adapters/UsageAdapter.swift` and `ClaudeAdapter.swift` / `AntigravityAdapter.swift`):
   - Provide a unique `providerID` (`String`), human-readable `displayName` (`String`), and `func fetch() async throws -> ProviderUsage`.
   - Map provider windows into `BucketGroup` and `Bucket` values (`Sources/GaugeCore/Models/Bucket.swift`).
2. **Register the adapter** in `AppRuntime.makeCoordinator(defaults:)` inside `Sources/GaugeApp/GaugeApp.swift` (and, if needed, add brand styling for the new `providerID` in `Sources/GaugeApp/Theme.swift` and `Sources/GaugeApp/Views/MenuBarLabel.swift` / `ProviderSection.swift`).
