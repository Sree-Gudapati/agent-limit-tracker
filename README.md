# Gauge

Gauge is a native macOS menu bar app that displays remaining usage and reset times for **Claude Code**, **Antigravity**, and **Codex (ChatGPT)**. It checks each CLI every 5 minutes, on wake, and when reopening the panel after 60 seconds. Gauge keeps the last good snapshot if a check fails and sends macOS notifications when a bucket crosses a configured threshold (25% and 10% by default).

The percentage beside the robot is the lowest remaining quota across all available providers and windows. Click for reset times and token history. A dash means no live quota is available. Each logo grays out clockwise as its tightest quota is consumed. The menu bar uses the [robot-excited](https://pictogrammers.com/library/mdi/icon/robot-excited/) icon from Pictogrammers (Apache 2.0).

[Install](#install-no-xcode-required) · [Build this branch](#building--running) · [Agent setup](#add-or-manage-agents) · [Custom JSON](#connecting-a-custom-harness) · [Settings](#settings--persistence)

## Feature tour

The screenshots below pair Gauge’s macOS views using sample data. To try the features on `feature/unified-settings` before release, [build the app from source](#app-bundle-recommended-for-development).

### Which limit will I hit first?

![Dark mode: the menu bar shows 43%, matching the lowest remaining quota in Limits. Activity shows a seven-day chart grouped by tool.](docs/screenshots/overview.png)

Here, **Codex has 72% left in its five-hour window and 43% left for the week**. That weekly limit puts **43%** beside the robot. Open **Limits** to see when each window resets. The colored portion of each logo shows how much of that provider’s tightest quota remains.

Gauge reads [Codex limits](#codex-chatgpt) through its local app server without starting a model turn. Claude Code and Antigravity use their own CLI usage commands.

### Where did the tokens go?

![Light mode: the same week grouped by provider, alongside the OpenCode filter and its three busiest models.](docs/screenshots/activity.png)

The same **599,000 tokens** appear in two views. **Harness** groups them by the tool you used. **Provider** groups them by where the requests went. In this example, OpenCode recorded 276,000 tokens across GPT, Claude and Gemini models. Switching views counts each of those records once.

- Click a row to see its three busiest models. Click a bar to inspect one day.
- Compare input, output and reasoning. Turn on **Include cache** to add reported cache reads and writes.
- Use [Activity](#activity) to understand local traffic. A provider label alone can’t tell you which subscription or API key paid for a request.

### Connect a tool

![The Add page shows four automatic integrations and four shortcuts. The Agents pane shows detected tools, capabilities and tracking switches.](docs/screenshots/agents.png)

Click **+** to check what Gauge found. Claude Code, Codex and Antigravity support limits and activity. OpenCode supplies local activity by provider and model. **Settings → Agents** lets you scan again, change executable paths or stop tracking individual tools.

**26 recognized names, four automatic integrations.** Copilot CLI, Muse Code, Cursor CLI and Grok Build have shortcuts. The other 18 names work through **Add custom agent or harness…**. All 22 additional tools need a usage file.

<details>
<summary>See all 26 names and bundled logos</summary>

![Catalog reference: the four built-in tools, four shortcuts and 18 additional recognized agents.](docs/screenshots/catalog.png)

</details>

### Bring your own CLI or harness

![Gauge recognizes “gemni” as Gemini CLI and fills in the setup prompt and JSON path. The icon editor offers optional background removal.](docs/screenshots/custom.png)

Enter a name to enable **Copy prompt**. Gauge recognizes aliases and minor typos offline. Here, `gemni` selects Gemini CLI’s logo, `gemini` command and `~/.gauge/gemini-activity.json` path while keeping the typed display name.

Paste the prompt into your tool to ask it to build a local exporter, or use **Browse…** to select an [existing JSON file](#connecting-a-custom-harness). The exporter keeps the file current; Gauge reads it on refresh. Click the icon to preview a custom image and optionally remove its background on-device with Apple Vision.

### Adjust alerts without leaving the menu bar

![Quick settings and the General pane share launch at login, notification status, alert switches, threshold controls and a test alert button.](docs/screenshots/settings.png)

**Hover over Settings** for quick controls. **Click Settings** or press **⌘,** in the panel to open the full window. Both views share the same preferences. Adjust warning and critical levels in five-point steps, disable either alert independently, or send a test alert to check macOS notification delivery. Switch to **Agents** to manage tracking.

## Setup and reference

### Add or manage agents

Click **+** next to Refresh. The dropdown switches to an **Add an agent** page (click **Back** or **×** to return). Like Omarchy's agents panel, it lists every supported agent in one place, and you don't need to open a separate window.

**Tracked automatically.** Gauge has built-in support for four agents. It checks for their CLIs and history folders at launch, on wake, whenever the dropdown opens, and on refresh. Each one it finds is switched on automatically.

| Agent | CLI | What Gauge reads | Install |
|---|---|---|---|
| Claude Code | `claude` | Limits + activity | `curl -fsSL https://claude.ai/install.sh \| bash` |
| Codex | `codex` | Limits + activity | `brew install --cask codex`, then `codex login` |
| Antigravity | `agy` | Limits + activity | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |
| OpenCode | `opencode` | Activity by provider and model | `curl -fsSL https://opencode.ai/install \| bash` |

Select a tile to see its status:
- **Tracking**: nothing else to do.
- **Off**: one click turns it back on.
- **Not found**: three steps (install, sign in once, click ↻) and a **Copy** button for the install command.

**Other agents.** The Add page shows Copilot CLI, Muse Code, Cursor CLI and Grok Build. The dot next to each one shows whether it's connected (green), installed but not connected (orange), or not found (gray). Select one to open its website, or click **Connect usage file…** to open the form with its name filled in.

**Custom agent or harness…** also recognizes Gemini CLI, Aider, Goose, Amp, Qwen Code, Crush, Pi, Hermes Agent, OpenClaw, OpenHands, Cline, Kilo Code, Kimi Code, Kiro, Mistral Vibe, DeepSeek Harness, Factory Droid and Oh My Pi. Recognition fills in a logo and setup instructions. These tools still need a usage file for tracking.

**Logos.** Every listed agent shows its own logo, and the logo depletes like the built-in ones. A custom harness gets an icon in one of three ways:
1. **Your own image:** click the icon in the add form, or use **… → Change icon…** in **Settings → Agents**. Turn on **Remove background** to preview an on-device cutout with Apple Vision. **Use Icon** saves a square PNG in `~/Library/Application Support/com.gauge.app/agent-icons/`. **Edit current icon…** works on that saved copy. To restore a removed background, choose the original image again. **Use default icon** removes the copy.
2. **A known name:** Gauge matches names, aliases and commands locally in Swift, including close spellings like `gemni` and `cluade`. Check **Recognized as** before copying the prompt. Gauge keeps your typed name as the display label.
3. **A monogram:** unknown or ambiguous names get initials on a color derived from the name, so the color stays the same between launches.

Logo credits: OpenCode, Cursor, Copilot, Gemini, Goose, Amp, Qwen, Muse, Grok, Pi, Hermes Agent, OpenClaw, OpenHands, Cline, Kilo Code, Kimi, Kiro, Mistral and DeepSeek marks come from [LobeHub Icons](https://github.com/lobehub/lobe-icons) (MIT, see `LobeIcons-LICENSE.txt`). Other sources: [Aider](https://aider.chat), [Crush](https://github.com/charmbracelet/crush/tree/main/internal/ui/notification), [Factory](https://factory.ai/apple-touch-icon.png) and [Oh My Pi](https://omp.sh/favicon.png). All marks belong to their respective owners.

**Manage.** **Settings → Agents** lists everything Gauge has detected. Switch an agent off there to drop it from quota polling, the menu bar percentage, alerts and token scans. Your choices persist across launches. If a CLI lives somewhere unusual, use the **…** menu beside it to choose the executable. **Scan again** rechecks without restarting Gauge.

#### Connecting a custom harness

1. Open **Settings → Agents → Add custom harness…** and enter a name, or select an agent under **+ → Other agents → Connect usage file…**.
2. Click **Copy prompt** and paste it into the harness. Once the exporter writes the displayed file (for example, `~/.gauge/cursor-activity.json`), click **Add**. Use **Browse…** for an existing JSON file. Gauge reads the file; the exporter needs a hook, schedule or manual run to keep it current.
3. Gauge re-reads the file on every refresh (every 5 minutes, or when you click ↻). `limits` become rows in **Limits**, and `activity`/`tokens` entries become bars in **Activity**. Gauge only uses the sections that were present when you connected the file.

Example:

```json
{
  "limits": [{"label":"Session","remainingPercent":75,"resetsAt":"2026-12-19T23:00:00Z"}],
  "activity": [
    {"timestamp":"2026-12-19T16:20:00Z","provider":"anthropic","model":"claude-sonnet",
     "inputTokens":1200,"outputTokens":340,"reasoningTokens":0,"cacheReadTokens":5000,"cacheWriteTokens":0}
  ]
}
```

Use unique limit labels, percentages from 0 to 100, and ISO 8601 timestamps with whole seconds. `resetsAt` is optional. Each entry is incremental; keep the last seven days of entries in the file. An entry needs `count` or at least one of the five token fields, and every field is optional apart from that. If you give both, `count` must be at least the sum of the fields, and the rest is shown as "Other". `provider` is optional: Gauge folds common spellings (`claude`, `claude-agent`, `codex`, `gemini`, …) into Anthropic, OpenAI and Google, and entries without one count as "Unknown provider". The older `"tokens": [{"timestamp": …, "count": 1200}]` form still works. Files must be 5 MB or smaller. Removing a harness disconnects it and leaves its file untouched.

### Activity

Gauge keeps two kinds of numbers apart:

- **Limits** are your plan quotas, read from each provider's own CLI (`claude /usage`, Codex's rate-limit API, `agy usage`). They are authoritative.
- **Activity** is the token traffic recorded on this Mac by whatever harness ran it. It is *not* plan usage, and Gauge never converts one into the other.

The Activity tab stacks seven local calendar days. **Harness | Provider** switches the grouping:

- **Harness** shows which tool did the work: Claude Code, Codex, Antigravity, OpenCode or a custom harness.
- **Provider** shows whose models served it. Claude used through OpenCode lands under Anthropic next to direct Claude Code use, and GPT models used through OpenCode land under OpenAI. OpenCode's own hosted models appear as "OpenCode Zen".

Click a row to filter and list its three busiest models, or click a bar to inspect one day. The line under the chart splits the selection into input, output, reasoning and cache tokens.

**Include cache** is off by default. Agents re-read their cached context on every turn, so cache reads are usually 95%+ of raw totals and make heavy harnesses look far bigger than they are. Turn it on to see the raw counts.

**Settings → Agents** shows what each agent supports, such as "Plan limits · Activity by model" or "Activity by provider and model". Agents under *Other agents* have no activity source until you connect a usage file.

Gauge reads Claude Code (`~/.claude/projects`, with the model per message), Codex (`~/.codex/sessions` and `archived_sessions`, with the model from each turn), Antigravity CLI (`~/.gemini/antigravity-cli/conversations/*.db`) and OpenCode (`~/.local/share/opencode/opencode.db`, with the provider and model of each message, in both the current and legacy schemas). Scans run locally, read-only, and keep only aggregate counts. Deleted sessions, other devices, unsupported log formats and sessions without counters may be missing. Gauge never extrapolates tokens from quota percentages.

### Codex (ChatGPT)

Install the Codex CLI with `brew install --cask codex`, run `codex login`, and
choose ChatGPT sign-in. Refresh Gauge to see remaining Codex usage and reset
times for the windows your plan reports. These limits apply to Codex; regular
ChatGPT messages have separate limits. Gauge uses the local `codex app-server`
`account/rateLimits/read` request without starting a model turn. For custom
installs, set `codexBinaryOverride` to the executable's absolute path.

## Install (no Xcode required)

1. Download the latest `Gauge.app.zip` from [Releases](../../releases/latest).
2. Unzip it and drag `Gauge.app` into `/Applications` (or run it from anywhere).
3. **First launch only:** right-click (or Control-click) `Gauge.app` and choose **Open**, then confirm in the dialog. This build is ad-hoc signed rather than notarized (no paid Apple Developer account), so a plain double-click gets blocked by Gatekeeper the first time — this one-time step tells macOS you trust it. Every launch after that works normally.
4. Click the new menu bar icon. Install the [`claude`](https://docs.claude.com/en/docs/claude-code) and/or [`agy`](https://antigravity.google/) CLI if you haven't already — Gauge reads their local quota commands, it doesn't talk to either service directly.

That's it — no Swift toolchain, no building from source, no Xcode project to open.

## Requirements

- macOS 14.0+
- Install `claude`, `agy`, or `codex` for live limits. Gauge can also show local token history without these executables.
- Swift 6 toolchain — **only if building from source** (see below); not needed to run a downloaded release

## Building & Running

### App bundle (recommended for development)

Build, assemble, and ad-hoc sign `Gauge.app` in the repository root:

```bash
bash Scripts/bundle.sh
open ./Gauge.app
```

Running the bundled `.app` via `open` gives Gauge a proper `CFBundleIdentifier` (`com.gauge.app`) and `LSUIElement = true` (menu bar only, no Dock icon), which are required for `UNUserNotificationCenter` and `SMAppService` login-item support.

### Cutting a release

Pushing a tag matching `v*.*.*` (e.g. `v1.0.0`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml): it runs the test suite, builds and ad-hoc signs `Gauge.app`, zips it, and publishes it as a GitHub Release with `Gauge.app.zip` attached — the exact file the Install section above points at.

```bash
git tag v1.0.0
git push origin v1.0.0
```

### Development build & tests

```bash
swift build
swift test
```

> **Note:** `swift run GaugeApp` works for UI iteration, but skips `UNUserNotificationCenter` and `SMAppService.mainApp` registration because an unbundled binary has no `.app` bundle or `CFBundleIdentifier`.

## Binary Resolution (LaunchServices `PATH`)

macOS apps launched via Finder or LaunchServices do not inherit your shell `PATH`. `BinaryResolver` (`Sources/GaugeCore/Process/BinaryResolver.swift`) avoids bare-`PATH` failures by checking, in order:

1. `UserDefaults` overrides (`claudeBinaryOverride` / `agyBinaryOverride`)
2. Known install paths (`~/.gemini/bin/agy`, `~/.local/bin`, `~/.opencode/bin/opencode`, `~/.claude/local/claude`)
3. Standard directories (`/usr/local/bin`, `/opt/homebrew/bin`)
4. Any directories present in the process `PATH`

## Settings & Persistence

Hover over **Settings** in the dropdown for quick access to launch at login, notification permissions, alert thresholds and a test alert. Click **Settings** or press **⌘,** in the panel to open the full window. **General** shares the same controls and preferences. **Agents** manages discovery, toggles, CLI locations and custom files.

### `UserDefaults` (`com.gauge.app`)

Currently read/written by `GaugeApp.swift`:

- `claudeBinaryOverride` (`String`) — optional explicit path to the `claude` CLI binary (wired in `AppRuntime.makeResolver`).
- `agyBinaryOverride` (`String`) — optional explicit path to the `agy` CLI binary (wired in `AppRuntime.makeResolver`).
- `launchAtLogin` (`Bool`) — toggles `SMAppService.mainApp` registration via `LoginItemManager.sync(with:)` at launch, and is now editable via the toggle in `SettingsView`.
- `hasRequestedNotificationAuth` (`Bool`) — tracks whether first-launch notification permission has been requested.
- `notificationsEnabled`, `warningNotificationsEnabled`, `criticalNotificationsEnabled` (`Bool`) — control alert delivery alongside macOS notification permissions.
- `warningThreshold`, `criticalThreshold` (`Double`) — remaining quota fractions for alerts, adjustable in five percentage point steps.

Example override via `defaults`:

```bash
defaults write com.gauge.app claudeBinaryOverride /path/to/claude
defaults write com.gauge.app agyBinaryOverride /path/to/agy
```

### Not yet configurable via `UserDefaults` or `SettingsView`

The following planned settings are currently fixed in code (or system-managed) and do not yet have `UserDefaults` keys or `SettingsView` controls:

- **Poll interval** — fixed at 300 seconds (`AppRuntime.pollInterval` in `Sources/GaugeApp/GaugeApp.swift`).
- **Display severity** — colors use `0.25` (warning) and `0.10` (critical) independently of alert preferences (`Severity` in `Sources/GaugeCore/Models/Bucket.swift`).

### Application Support files

Persisted under `~/Library/Application Support/com.gauge.app/` (or `~/Library/Application Support/Gauge/` when unbundled):

- `usage-cache.json` — last-good `ProviderUsage` snapshot per provider.
- `samples.json` — rolling 7-day append log of `(timestamp, providerID, bucketID, remainingFraction)` samples.
- `fired-notifications.json` — deduplication keys for threshold notifications already delivered in the current reset window.

## Adding a Provider

1. **Conform to `UsageAdapter`** in `Sources/GaugeCore/Adapters/` (see `Sources/GaugeCore/Adapters/UsageAdapter.swift` and `ClaudeAdapter.swift` / `AntigravityAdapter.swift`):
   - Provide a unique `providerID` (`String`), human-readable `displayName` (`String`), and `func fetch() async throws -> ProviderUsage`.
   - Map provider windows into `BucketGroup` and `Bucket` values (`Sources/GaugeCore/Models/Bucket.swift`).
2. **Register the adapter** in `Sources/GaugeCore/AgentDiscovery.swift` and add brand styling in `Theme.swift` and `ProviderSection.swift`.
