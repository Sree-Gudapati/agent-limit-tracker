# Agent usage menu bar app — design

**Date:** 2026-12-19
**Status:** awaiting approval
**Working name:** Gauge *(my call — swap freely, it only appears in the bundle name and the About string)*

---

## Intent and why

Checking how much AI quota is left currently means opening each tool and
hunting for the number — Claude Code's `/usage`, Antigravity's own UI. That's
a context switch to answer a question that takes one glance.

This app puts the answer in the macOS menu bar permanently. Click it and a
panel lists each connected provider with how much is left in each of its
limit windows, and when each window resets.

The reset time matters as much as the percentage. The real question behind
"how much is left" is usually **"can I keep going, or should I wait?"** — and
that's unanswerable without knowing whether the window turns over in 40
minutes or six days.

## Goals

- At-a-glance remaining usage for **Claude Code** and **Antigravity**, without
  opening either.
- Show every limit window each provider enforces, with its reset time.
- Always running, no interaction needed to stay current.
- Free to run. No tokens consumed, no API billing.
- Degrade honestly — a provider that can't be read says so.
- **Warn before running out.** A macOS notification when a bucket crosses a
  fixed low threshold, so the user finds out without having to glance up.

## Non-goals

- Historical charts, trends, or burn-rate projection.
- Cost or spend tracking in dollars.
- Token counting, per-session or per-project breakdowns.
- Providers beyond the two above. Cursor, Codex, OpenCode and others are
  explicitly out of scope for this version (see *Constraints* for why that's
  not just prioritisation).
- **Predictive / burn-rate warnings.** "At this rate you'll run out in 20
  minutes" is explicitly wanted *later*, and explicitly not now. v1 fires on
  fixed thresholds only. See *Notifications* for the one accommodation made
  so this isn't painful to add.

## Anti-goals

Things that would make this a failure even if it technically worked:

- **Showing a stale number as if it were live.** If the app can't reach a
  provider, a confidently-displayed old percentage is worse than no app —
  the user makes a plan on a number that isn't true any more.
- **Costing anything to run.** A usage tracker that itself consumes quota is
  self-defeating.
- **Requiring a logged-in browser session, cookie jar, or periodic re-auth.**
- **One broken provider taking down the other.**

## Constraints

- macOS only. Swift 6.4 and Xcode are present on the target machine.
- **Usage data is only available where a provider chooses to expose it.**
  Both target providers happen to ship a headless command that returns real
  server-side numbers. Most others (Cursor, ChatGPT/Codex) do not, and would
  require scraping a logged-in web session — which is why they're a non-goal
  rather than a backlog item.
- Claude's output is **human-readable text**, not structured data, so its
  adapter is a regex over prose and a wording change upstream can break it.
  Antigravity returns real JSON and is far more stable.
- **Apps launched by LaunchServices do not inherit the shell `PATH`.** The
  app cannot invoke `claude` or `agy` by bare name. This is the single most
  likely cause of "works in Xcode, two error rows from Finder".

## Data sources

Both verified working on 2026-12-18, both free and fast.

### Claude Code

```
claude -p "/usage" --output-format json
```

~1.7s. Returns `total_cost_usd: 0`, `num_turns: 0`, zero tokens — it is a
metadata call, not an inference call. Usage text sits in `.result`:

```
Current session: 43% used · resets Dec 19 at 1:10am (America/Los_Angeles)
Current week (all models): 14% used · resets Dec 19 at 12pm (America/Los_Angeles)
```

Two buckets: **session** and **week**. Reported as **percent used**, with a
localised human-readable reset string that must be parsed.

Two parsing details settled here rather than left to discover:

- **The reset string carries no year** (`Dec 19 at 1:10am`). Parse against the
  current year, and if the result lands in the past, roll forward one year.
  Otherwise every session near New Year reads as already reset.
- **This output shape assumes a subscription.** The first line
  (`You are currently using your subscription…`) differs for API-billing
  accounts, where these percentages may be absent entirely. If the expected
  lines aren't found, the adapter **throws** and the provider shows its error
  row. It must never fall back to a default or a zero.

The same output carries a "what's contributing to your usage" breakdown that
is explicitly approximate and machine-local. **Ignore it entirely** — only the
session and week percentages are server-truth, and only those are displayed.

### Antigravity

```
agy usage --json
```

~2.7s, zero tokens. Structured, under `command.data`:

```json
{"groups":[{"name":"Gemini Models",
  "buckets":[
    {"id":"gemini-weekly","window":"weekly",
     "remaining_fraction":0.8964399099349976,
     "reset_time":"2026-12-26T04:55:55Z"},
    {"id":"gemini-5h","window":"5h",
     "remaining_fraction":0.604093074798584,
     "reset_time":"2026-12-19T09:55:55Z"}]}]}
```

Two buckets: **5h** and **weekly**. Reported as **fraction remaining**, with
ISO-8601 UTC reset timestamps.

**`groups` is an array and must be treated as one.** Today it holds a single
`"Gemini Models"` group, but the field exists because Antigravity can meter
several model families separately. Render each group as its own labelled
sub-section under the Antigravity provider, rather than assuming `groups[0]`
and silently hiding the rest. The group's `description` (`Models within this
group: …`) is good tooltip text.

> Note the two providers count in opposite directions. Claude reports percent
> *used*; Antigravity reports fraction *remaining*. Getting this backwards
> shows a reassuring number when nearly out, so normalisation is load-bearing.

## Approaches considered

**1. Native Swift app (SwiftUI `MenuBarExtra`) — chosen.**
One target, no runtime dependencies, full control of the panel. Costs an
Xcode project and a rebuild per tweak.

**2. SwiftBar plugin.** A single script rendered by the SwiftBar host —
roughly 60 lines and working in an hour. Rejected because the UI ceiling is a
text menu: no real progress bars, no custom layout, and it adds a third-party
app as a hard dependency. The brief was a panel, not a menu.

**3. Native app + external script adapters.** Option 1, but providers are
drop-in scripts in `~/.config/` emitting normalised JSON. Rejected *for now*
as speculative generality at two providers — it buys extensibility that only
pays off when adding a third, and costs a versioned contract plus
broken-script error surfacing. The adapter boundary in option 1 is a protocol
with two conformances, so promoting to this later is contained, not a rewrite.

## Architecture

```
Timer (5 min) ─┐
Panel open ────┼─→ UsageCoordinator ─→ [UsageAdapter] ─→ Process ─→ CLI
Manual refresh ┘          │
                          ├─→ in-memory state ─→ SwiftUI views
                          └─→ disk cache (last good per provider)
```

### The adapter boundary

```swift
protocol UsageAdapter {
    var providerID: String { get }        // "claude" | "antigravity"
    var displayName: String { get }       // "Claude Code" | "Antigravity"
    func fetch() async throws -> ProviderUsage
}

struct ProviderUsage {
    let providerID: String
    let buckets: [Bucket]
    let fetchedAt: Date
}

struct Bucket: Identifiable {
    let id: String                        // "session" | "week" | "5h" | "weekly"
    let label: String                     // "Session", "This week", "5 hours"
    let remainingFraction: Double         // 0.0 … 1.0, ALWAYS remaining
    let resetsAt: Date?                   // nil if unparseable
}
```

**Every adapter normalises to `remainingFraction`.** Claude's adapter converts
(`1.0 - used/100`); Antigravity's passes `remaining_fraction` through. No view
code ever knows which direction a provider counts.

`resetsAt` is optional on purpose: Claude's reset string is localised prose
and may fail to parse even when the percentage parses fine. A bucket with a
good percentage and no reset time still renders — it just omits that line.
Losing the reset time must not discard the number.

### Fetching

- Both adapters run **concurrently** on each refresh.
- **15s timeout** per adapter; kill the process on expiry.
- Failures are **per-provider**. One throwing adapter never prevents the other
  from rendering.
- Binary resolution, in order: user override from settings → known install
  paths (`~/.gemini/bin/agy`, the `claude` native install location) →
  `/usr/bin/env` lookup against a reconstructed login `PATH`. Resolve once at
  launch, re-resolve on failure. *This is the LaunchServices `PATH` problem —
  do not skip it.*

### Refresh policy

- Every **5 minutes** on a timer.
- On panel open, if cached data is older than **60 seconds**.
- Manual refresh button in the panel header.
- **On wake from sleep** (`NSWorkspace.didWakeNotification`). A timer does not
  fire while the machine is asleep, so a laptop opened in the morning would
  otherwise show last night's numbers until the next interval elapsed — and a
  reset has almost certainly happened in between. This is the most common way
  the app would be quietly wrong.

Both calls are free and sub-3s, so this costs two short-lived subprocesses per
interval and nothing else. Interval configurable in settings.

### Caching and failure

- Last good `ProviderUsage` per provider persisted to Application Support,
  reloaded at launch so the panel has content immediately instead of blank.
- A failed provider renders as an error row: a plain message plus
  `last good 22m ago · 60% / 90%`. The failure is stated; the stale numbers are
  clearly labelled as stale. Never a bare old percentage styled as live.
- Menu bar for a failed provider: grey ring, em dash instead of a number.

## Visual design

All of the following was decided against rendered mockups at true size.

### Menu bar item (collapsed)

**One reading per provider**, side by side: `◐ 57 · ◔ 60`. Each provider shows
its own **tightest bucket** — the lowest `remainingFraction` across its windows
and, for Antigravity, across all groups.

*Lowest fraction wins outright, with no weighting for how soon the window
resets.* A weekly bucket at 10% therefore outranks a session at 20%, even
though the session is the one actually about to block you. Simple and
predictable beats clever here; the panel shows every bucket for the full
picture. Worth revisiting only if it proves misleading in daily use.

Chosen over a single global number (can't tell providers apart), icon-only
(needs a click for any real information), and quiet-until-low (nothing to read
on a routine check). Cost accepted: it's the widest option and grows with each
provider — acceptable at two, and a known reason to revisit if that changes.

### Rings

- **Claude:** solid brand orange `#D97757`, draining to a 20%-opacity track of
  the same hue.
- **Antigravity:** the five-stop spectrum from its mark, **compressed into the
  live arc** — all five colours always present, the arc shrinking as quota is
  spent. Keeps the mark recognisable at every level, at the cost of becoming a
  short multicolour dash below ~25%.

Antigravity stops: `#FF9A2B → #FF4E6A → #8B5CF6 → #3B82F6 → #22C55E`.
These live as five named constants in one place. At 12–13px the candidate
palettes were not meaningfully distinguishable, so this is a low-stakes
choice, deliberately made once and easy to revise.

### Bars (panel)

Same five stops, but **pinned to the full track width** rather than compressed
— `background-size` equal to the track, so each colour keeps its position and
bar length reads as a quantity. Claude's bars are flat `#D97757`.

The ring and the bar deliberately use *different* gradient behaviours: the
ring is 12px and needs brand recognition, the bar has ~276px and needs to read
as a measurement.

### Severity

Brand colour can't double as a severity signal, so **the number carries it**:

| Remaining | Number colour |
|---|---|
| > 25% | normal |
| 10–25% | amber `#f0b232` |
| < 10% | red `#f26d6d` |

Rings stay on-brand at every level. Thresholds configurable.

## Notifications

A macOS notification fires when a bucket's `remainingFraction` **crosses
down** through a fixed threshold. Same thresholds as the severity colours, so
the bar and the notification never disagree:

| Threshold | Notification |
|---|---|
| 25% | "Claude Code session at 24% — resets in 2h 20m" |
| 10% | "Claude Code session at 9% — resets in 41m" |

Both the percentage and the reset time go in the body, because "9% left" and
"9% left, resets in 41 minutes" call for completely different decisions.

### Firing exactly once per window

The dedupe key is:

```
(providerID, bucketID, threshold, resetsAt)
```

Including `resetsAt` is what makes this work. A fired key is remembered; when
the window rolls over, the provider reports a new `resetsAt`, the key changes,
and the threshold becomes eligible again. No timers, no manual expiry, no
"has it been a week yet" arithmetic — the provider's own reset timestamp is
the source of truth.

Fired keys persist to disk alongside the cache, so restarting the app doesn't
re-fire warnings for a window the user already knows about. Prune keys whose
`resetsAt` is in the past.

### Edge cases, settled

- **Crossing two thresholds between polls** (35% → 8% in one interval): fire
  only the most severe crossed, once. Two notifications a second apart is noise.
- **Already below threshold at launch:** fire. The user has not been told yet
  in this window, and the dedupe key ensures it happens only once.
- **A failed provider never fires anything.** Absence of data is not a low
  reading, and inventing a warning from a stale cache is the anti-goal.
- **Permission denied:** degrade silently to menu bar colouring alone, and
  show the denied state in settings rather than nagging. Request authorisation
  on first launch.

### The one accommodation for predictive, later

Each refresh appends a `(timestamp, providerID, bucketID, remainingFraction)`
sample to a rolling log capped at 7 days, stored next to the cache. v1 never
reads it — nothing is built on it now.

*My call, and easy to strike.* It's roughly twenty lines and a few hundred KB,
and burn-rate forecasting is impossible without history. Adding the log later
means the feature ships blind and stays useless until a week of data
accumulates. Collecting from day one costs almost nothing and removes that
dead period entirely. If you'd rather keep v1 strictly minimal, delete this
section — nothing else depends on it.

### Light and dark

**All mockups were drawn dark; the app must support both appearances.** macOS
panels follow system appearance, and the menu bar itself inverts with the
desktop. Two specific consequences:

- The ring's centre hole is painted with the surface colour behind it, so it
  must be a **semantic** colour (panel background / menu bar background), not
  the hard-coded `#242428` and `#2b2b30` used in the mockups. Hard-coding it
  produces a dark dot floating in a light panel.
- Both brand palettes were chosen against dark. Check `#FF9A2B` and `#22C55E`
  for contrast on a light panel, and darken the stops for light mode if they
  wash out. The Claude orange `#D97757` is safe in both.

### Panel layout

300px wide. Per provider: a name row with the provider's ring, then one block
per bucket — label, percentage, bar, and a reset line reading
`resets in 2h 20m · 1:10 AM`. Footer: `Updated 2m ago` on the left,
`Settings · Quit` on the right.

Chosen over a ring grid (rings compare badly, and a two-across row assumes
every provider has exactly two buckets) and dense rows (drops the reset times,
which is half the value).

Height is ~290px at two providers and grows ~70px each. Acceptable in a
dropdown.

## Packaging

- `LSUIElement` — menu bar only, no Dock icon, no app switcher entry.
- Launch at login via `SMAppService`, toggleable in settings.
- Settings in `UserDefaults`: binary path overrides, poll interval, severity
  thresholds, launch-at-login, notifications on/off.
- `UNUserNotificationCenter` authorisation requested on first launch.

## Left to the builder

- Xcode project vs Swift Package Manager layout, and target structure.
- How `Process` invocation is wrapped and made testable — adapters should be
  unit-testable against **recorded CLI output fixtures** rather than live
  commands, since the parsers are the part most likely to break.
- Whether the panel is `MenuBarExtra(.window)` throughout or drops to AppKit
  `NSPopover` if SwiftUI's sizing proves awkward.
- Exact settings UI (a small window vs an inline panel section).
- Date formatting helpers for "resets in 2h 20m".
- Satisfying Swift 6 strict concurrency across the adapter boundary —
  `ProviderUsage` and `Bucket` are value types and should be `Sendable`
  trivially, but the `Process` wrapper will need care.
- App icon and bundle identifier.
- VoiceOver labels for the rings and bars (the rings are decorative; the
  percentages and reset times carry the information).

## Decided in conversation

- **Notifications are in.** Fixed thresholds only, at 25% and 10%. Predictive
  burn-rate warnings are wanted later and are a non-goal for v1.
