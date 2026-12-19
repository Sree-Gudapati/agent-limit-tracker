# Agent Usage Menu Bar App — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A macOS menu bar app showing remaining Claude Code and Antigravity quota per limit window, with threshold notifications before you run out.

**Architecture:** A SwiftPM package with a pure-logic `GaugeCore` library (adapters, parsing, coordination, persistence, notification logic) and a thin `GaugeApp` SwiftUI executable. All parsing and decision logic lives in `GaugeCore` and is unit-tested against recorded CLI fixtures — no test ever shells out to a real CLI. A `Scripts/bundle.sh` wraps the executable into `Gauge.app` with the `LSUIElement` Info.plist.

**Tech Stack:** Swift 6.4, SwiftUI (`MenuBarExtra`), Swift Testing (`import Testing`), `UserNotifications`, `ServiceManagement`. Zero third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-19-agent-usage-menu-bar-design.md`

## Global Constraints

- Swift 6.4, `// swift-tools-version: 6.0`, platform `.macOS(.v14)`. Strict concurrency is on; all model types are `Sendable`.
- **Zero third-party dependencies.** `Package.swift` has an empty `dependencies` array.
- Every adapter normalises to `remainingFraction: Double` in `0.0...1.0`, **always remaining**, never used.
- Severity thresholds, stated as exact boundaries (the spec's table is
  `> 25%` normal, `10–25%` amber, `< 10%` red, so both endpoints are amber):
  - `.normal` when `fraction > 0.25`
  - `.warning` when `0.10 <= fraction <= 0.25`
  - `.critical` when `fraction < 0.10`

  These same constants drive colours and notification crossings — one
  definition, on `Severity`, used by both.
- Poll interval 5 minutes (300s); panel-open refresh if cache older than 60s; adapter timeout 15 seconds.
- Antigravity stops, in order: `#FF9A2B`, `#FF4E6A`, `#8B5CF6`, `#3B82F6`, `#22C55E`. Claude: `#D97757`.
- Severity colours: amber `#f0b232`, red `#f26d6d`.
- Ring gradient is **compressed into the live arc**; bar gradient is **pinned to full track width**.
- Bundle is `LSUIElement = true` — no Dock icon.
- Commit after every task.

## Review Focus

Failure modes the spec implies that no task's happy path exercises. Each has a test assigned to the task that owns the code.

1. **A CLI binary is missing or not executable** — resolution fails, that provider shows its error row, the other still renders. *(Task 3, Task 9)*
2. **A CLI hangs past the timeout** — the process is killed and the adapter throws rather than the panel freezing forever. *(Task 2)*
3. **Truncated or malformed JSON from `agy`** — adapter throws a parse error; no crash, no partial garbage. *(Task 5)*
4. **`remainingFraction` outside `0...1`** (clock skew, upstream bug) — clamped before display so bars can't overflow their track or render negative width. *(Task 1)*
5. **`resetsAt` already in the past** (stale cache, sleep, skew) — formatter renders "resets now" rather than a negative duration like "resets in -3h". *(Task 10)*

---

## File Structure

```
Package.swift
Sources/GaugeCore/
  Models/Bucket.swift              ProviderUsage, Bucket, Severity
  Adapters/UsageAdapter.swift      protocol + AdapterError
  Adapters/ClaudeAdapter.swift     parses /usage prose
  Adapters/AntigravityAdapter.swift decodes agy JSON
  Process/CommandRunner.swift      protocol + ProcessRunner (timeout, kill)
  Process/BinaryResolver.swift     PATH-independent binary lookup
  Coordinator/UsageCoordinator.swift  orchestration + state
  Coordinator/UsageCache.swift     last-good persistence
  Coordinator/SampleLog.swift      rolling 7-day samples
  Notifications/ThresholdNotifier.swift  crossing detection + dedupe
Sources/GaugeApp/
  GaugeApp.swift                   @main, MenuBarExtra, lifecycle
  Theme.swift                      palettes, semantic colours
  Formatters.swift                 "resets in 2h 20m"
  Views/RingView.swift  GradientBar.swift  BucketRow.swift
  Views/ProviderSection.swift  PanelView.swift  MenuBarLabel.swift
  Views/SettingsView.swift
Tests/GaugeCoreTests/*.swift
Tests/Fixtures/*.json
Scripts/bundle.sh
```

## Parallelisation

Tasks within a wave touch disjoint files and may run concurrently.

| Wave | Tasks | Depends on |
|---|---|---|
| 1 | Task 1 | — |
| 2 | Tasks 2, 3, 6, 7, 8 | Task 1 |
| 3 | Tasks 4, 5, 10, 11 | Tasks 1–2 |
| 4 | Task 9 | Tasks 1–8 |
| 5 | Task 12 | Tasks 9, 11 |
| 6 | Task 13 | all |

---

### Task 1: Package skeleton and domain models

**Files:**
- Create: `Package.swift`, `Sources/GaugeCore/Models/Bucket.swift`
- Test: `Tests/GaugeCoreTests/BucketTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  ```swift
  public struct Bucket: Sendable, Identifiable, Codable, Equatable {
      public let id: String          // "session" | "week" | "5h" | "weekly"
      public let label: String       // "Session" | "This week" | "5 hours"
      public let remainingFraction: Double   // clamped 0...1
      public let resetsAt: Date?
      public init(id: String, label: String, remainingFraction: Double, resetsAt: Date?)
      public var severity: Severity { get }
  }
  public struct ProviderUsage: Sendable, Codable, Equatable {
      public let providerID: String  // "claude" | "antigravity"
      public let groups: [BucketGroup]
      public let fetchedAt: Date
      public var tightestBucket: Bucket? { get }
  }
  public struct BucketGroup: Sendable, Codable, Equatable {
      public let name: String?       // nil when provider has no grouping
      public let buckets: [Bucket]
  }
  public enum Severity: Sendable, Equatable { case normal, warning, critical }
  ```

- [ ] **Step 1: Write the failing tests**

```swift
@Test func initClampsFractionAboveOne() {
    #expect(Bucket(id: "a", label: "A", remainingFraction: 1.4, resetsAt: nil).remainingFraction == 1.0)
}
@Test func initClampsNegativeFraction() {
    #expect(Bucket(id: "a", label: "A", remainingFraction: -0.2, resetsAt: nil).remainingFraction == 0.0)
}
@Test func severityThresholds() {
    #expect(bucket(0.26).severity == .normal)
    #expect(bucket(0.25).severity == .warning)   // upper boundary inclusive
    #expect(bucket(0.10).severity == .warning)   // lower boundary inclusive
    #expect(bucket(0.09).severity == .critical)
    #expect(bucket(1.00).severity == .normal)
    #expect(bucket(0.00).severity == .critical)
}
@Test func tightestBucketIsLowestAcrossAllGroups() {
    // two groups; lowest fraction lives in the second group
    #expect(usage.tightestBucket?.id == "weekly")
}
@Test func tightestBucketIsNilWhenNoBuckets() {
    #expect(ProviderUsage(providerID: "x", groups: [], fetchedAt: .now).tightestBucket == nil)
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter BucketTests`. Expected: build failure, types undefined.
- [ ] **Step 3: Write `Package.swift`** — `swift-tools-version: 6.0`, platform `.macOS(.v14)`, empty `dependencies`, targets `GaugeCore` (library), `GaugeApp` (executable, depends on GaugeCore), `GaugeCoreTests`.
- [ ] **Step 4: Implement the five types above in `Models/Bucket.swift`.** Clamping happens in `Bucket.init`, so no call site can construct an out-of-range value. `severity` uses the threshold constants; declare them as `public static let warningThreshold = 0.25` / `criticalThreshold = 0.10` on `Severity` so views and the notifier share one definition.
- [ ] **Step 5: Run tests** — `swift test --filter BucketTests`. Expected: PASS.
- [ ] **Step 6: Commit** — `feat: package skeleton and domain models`

---

### Task 2: CommandRunner with timeout

**Files:**
- Create: `Sources/GaugeCore/Process/CommandRunner.swift`
- Test: `Tests/GaugeCoreTests/CommandRunnerTests.swift`

**Interfaces:**
- Consumes: nothing from Task 1.
- Produces:
  ```swift
  public protocol CommandRunner: Sendable {
      func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String
  }
  public struct ProcessRunner: CommandRunner { public init() }
  public enum CommandError: Error, Equatable {
      case timedOut, nonZeroExit(code: Int32, stderr: String), launchFailed(String)
  }
  ```

- [ ] **Step 1: Write the failing tests** — drive the real `ProcessRunner` against `/bin/sh` so no fixture is needed.

```swift
@Test func capturesStdout() async throws {
    let out = try await ProcessRunner().run(
        executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo hello"], timeout: .seconds(5))
    #expect(out.trimmingCharacters(in: .whitespacesAndNewlines) == "hello")
}
@Test func throwsTimedOutAndKillsProcess() async throws {
    let start = ContinuousClock.now
    await #expect(throws: CommandError.timedOut) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"), arguments: ["-c", "sleep 30"], timeout: .milliseconds(300))
    }
    #expect(ContinuousClock.now - start < .seconds(3))  // returned promptly, did not wait 30s
}
@Test func throwsNonZeroExitWithStderr() async throws {
    await #expect(throws: CommandError.self) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo boom >&2; exit 3"], timeout: .seconds(5))
    }
}
@Test func throwsLaunchFailedForMissingExecutable() async throws {
    await #expect(throws: CommandError.self) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/nonexistent/binary"), arguments: [], timeout: .seconds(5))
    }
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter CommandRunnerTests`.
- [ ] **Step 3: Implement `ProcessRunner`.** Use `Foundation.Process` with `Pipe`s for stdout and stderr, bridged to async via `withCheckedThrowingContinuation`. Race the process against `Task.sleep(for: timeout)`; on timeout send `SIGKILL` via `process.terminate()` then `kill(process.processIdentifier, SIGKILL)` and throw `.timedOut`. **Read both pipes on background queues before waiting** — a child that fills the 64KB pipe buffer while the parent blocks on `waitUntilExit()` deadlocks.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: process runner with timeout and kill`

---

### Task 3: Binary resolution independent of PATH

**Files:**
- Create: `Sources/GaugeCore/Process/BinaryResolver.swift`
- Test: `Tests/GaugeCoreTests/BinaryResolverTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct BinaryResolver: Sendable {
      public init(fileManager: FileManager = .default,
                  overrides: [String: String] = [:],
                  searchPaths: [String]? = nil)
      public func resolve(_ name: String) throws -> URL
  }
  public enum ResolveError: Error, Equatable { case notFound(String) }
  ```

Default search order per the spec: user override → known install locations → each directory of a reconstructed login `PATH`. Known locations: `~/.gemini/bin/agy`, `~/.local/bin/claude`, `~/.claude/local/claude`, `/usr/local/bin`, `/opt/homebrew/bin`.

- [ ] **Step 1: Write the failing tests** — use a temp directory with a real executable file so no mocking of `FileManager` is needed.

```swift
@Test func overrideWinsOverSearchPaths() throws
@Test func findsExecutableInSearchPath() throws
@Test func skipsNonExecutableFileOfSameName() throws   // mode 0644 is not a hit
@Test func throwsNotFoundWhenAbsent() throws
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement `resolve`.** Check `isExecutableFile(atPath:)`, not merely `fileExists`. Expand `~` with `NSString.expandingTildeInPath`. When `searchPaths` is nil, build it from the known locations above plus `PATH` split on `:`.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: PATH-independent binary resolver`

---

### Task 4: Claude adapter

**Files:**
- Create: `Sources/GaugeCore/Adapters/UsageAdapter.swift`, `Sources/GaugeCore/Adapters/ClaudeAdapter.swift`
- Create: `Tests/Fixtures/claude-usage.json`, `Tests/Fixtures/claude-usage-api-billing.json`
- Test: `Tests/GaugeCoreTests/ClaudeAdapterTests.swift`

**Interfaces:**
- Consumes: `Bucket`, `ProviderUsage`, `BucketGroup` (Task 1); `CommandRunner`, `CommandError` (Task 2).
- Produces:
  ```swift
  public protocol UsageAdapter: Sendable {
      var providerID: String { get }
      var displayName: String { get }
      func fetch() async throws -> ProviderUsage
  }
  public enum AdapterError: Error, Equatable {
      case parseFailed(String), binaryUnavailable(String), commandFailed(String)
  }
  public struct ClaudeAdapter: UsageAdapter {
      public init(runner: CommandRunner, executable: URL,
                  timeout: Duration = .seconds(15),
                  now: @Sendable @escaping () -> Date = Date.init)
      public static func parse(result: String, now: Date) throws -> [Bucket]   // exposed for tests
  }
  ```

Invokes `claude -p "/usage" --output-format json`, decodes the envelope, reads `.result`, parses the prose.

**`Tests/Fixtures/claude-usage.json`** — record verbatim; `result` contains:
```
Current session: 43% used · resets Dec 19 at 1:10am (America/Los_Angeles)
Current week (all models): 14% used · resets Dec 19 at 12pm (America/Los_Angeles)
```

- [ ] **Step 1: Write the failing tests**

```swift
@Test func parsesSessionAndWeekAsRemainingNotUsed() throws {
    let b = try ClaudeAdapter.parse(result: fixture("claude-usage"), now: ref)
    #expect(b[0].id == "session"); #expect(abs(b[0].remainingFraction - 0.57) < 0.001)
    #expect(b[1].id == "week");    #expect(abs(b[1].remainingFraction - 0.86) < 0.001)
}
@Test func parsesResetTimesInStatedTimeZone() throws   // 1:10am America/Los_Angeles → expected UTC instant
@Test func rollsResetYearForwardWhenItWouldBeInThePast() throws {
    // now = Dec 31; reset string "Jan 2 at 9am" must land next year, not this one
}
@Test func throwsParseFailedOnApiBillingOutput() throws {
    #expect(throws: AdapterError.self) {
        try ClaudeAdapter.parse(result: fixture("claude-usage-api-billing"), now: ref)
    }
}
@Test func keepsBucketWhenResetStringIsUnparseable() throws {
    // percentage parses, reset does not → bucket present, resetsAt == nil
}
@Test func ignoresContributingUsageBreakdown() throws {
    #expect(try ClaudeAdapter.parse(result: fixture("claude-usage"), now: ref).count == 2)
}
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement `parse` and `fetch`.** Match percentages with a regex anchored on `Current session:` and `Current week`; convert `1.0 - used/100`. Parse the reset clause with `DateFormatter` using the time zone named in the parenthetical; if the parsed date precedes `now`, add one year. A missing or unmatched percentage line throws `.parseFailed` — never a default value. `fetch` runs the command with `timeout`, decodes the envelope, calls `parse`, and wraps the result in a single `BucketGroup(name: nil, buckets:)` since Claude has no grouping. It maps `CommandError` to `AdapterError.commandFailed`.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: Claude Code usage adapter`

---

### Task 5: Antigravity adapter

**Files:**
- Create: `Sources/GaugeCore/Adapters/AntigravityAdapter.swift`
- Create: `Tests/Fixtures/agy-usage.json`, `Tests/Fixtures/agy-usage-multigroup.json`, `Tests/Fixtures/agy-usage-truncated.json`
- Test: `Tests/GaugeCoreTests/AntigravityAdapterTests.swift`

**Interfaces:**
- Consumes: Task 1 models, Task 2 `CommandRunner`, Task 4 `UsageAdapter` + `AdapterError`.
- Produces:
  ```swift
  public struct AntigravityAdapter: UsageAdapter {
      public init(runner: CommandRunner, executable: URL, timeout: Duration = .seconds(15))
      public static func parse(json: Data) throws -> [BucketGroup]
  }
  ```

Invokes `agy usage --json`; buckets live at `command.data.groups[].buckets[]` with `remaining_fraction` and ISO-8601 `reset_time`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func decodesBothBucketsWithRemainingFractionPassedThrough() throws {
    let g = try AntigravityAdapter.parse(json: fixtureData("agy-usage"))
    #expect(g[0].buckets.map(\.id) == ["gemini-weekly", "gemini-5h"])
    #expect(abs(g[0].buckets[0].remainingFraction - 0.8964399099349976) < 1e-9)
}
@Test func parsesIso8601ResetTimes() throws   // "2026-12-26T04:55:55Z"
@Test func preservesAllGroupsNotJustFirst() throws {
    #expect(try AntigravityAdapter.parse(json: fixtureData("agy-usage-multigroup")).count == 2)
}
@Test func mapsWindowToHumanLabel() throws {
    // "weekly" → "This week", "5h" → "5 hours"
}
@Test func throwsOnTruncatedJson() throws {
    #expect(throws: AdapterError.self) { try AntigravityAdapter.parse(json: fixtureData("agy-usage-truncated")) }
}
@Test func throwsWhenGroupsKeyMissing() throws
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement.** `Codable` structs mirroring the envelope with `CodingKeys` for the snake_case fields; `ISO8601DateFormatter` for `reset_time`. Map `window` to label via a dictionary with a fallback to the raw `window` string so an unknown window still renders. Wrap `DecodingError` as `AdapterError.parseFailed`.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: Antigravity usage adapter`

---

### Task 6: Last-good cache

**Files:**
- Create: `Sources/GaugeCore/Coordinator/UsageCache.swift`
- Test: `Tests/GaugeCoreTests/UsageCacheTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct UsageCache: Sendable {
      public init(directory: URL)
      public func load() -> [String: ProviderUsage]
      public func save(_ snapshot: [String: ProviderUsage]) throws
  }
  ```

- [ ] **Step 1: Write the failing tests**

```swift
@Test func roundTripsSnapshotThroughDisk() throws
@Test func returnsEmptyWhenFileAbsent() throws
@Test func returnsEmptyOnCorruptFileRatherThanThrowing() throws  // a cache is disposable
@Test func createsDirectoryIfMissing() throws
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** with `JSONEncoder`/`JSONDecoder` writing `usage-cache.json` in `directory`. `load()` never throws.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: last-good usage cache`

---

### Task 7: Rolling sample log

**Files:**
- Create: `Sources/GaugeCore/Coordinator/SampleLog.swift`
- Test: `Tests/GaugeCoreTests/SampleLogTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct Sample: Sendable, Codable, Equatable {
      public let timestamp: Date, providerID: String, bucketID: String, remainingFraction: Double
  }
  public struct SampleLog: Sendable {
      public init(directory: URL, retention: TimeInterval = 7 * 24 * 3600)
      public func append(_ samples: [Sample], now: Date) throws
      public func load() -> [Sample]
  }
  ```

Spec note: v1 writes but never reads this. Tests are the only reader.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func appendsSamplesAcrossCalls() throws
@Test func prunesSamplesOlderThanRetention() throws   // 8-day-old sample dropped, 6-day kept
@Test func returnsEmptyOnCorruptFile() throws
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** as a JSON array in `samples.json`, pruned on each `append` by comparing against `now - retention`.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: rolling sample log for future burn-rate`

---

### Task 8: Threshold crossing and dedupe

**Files:**
- Create: `Sources/GaugeCore/Notifications/ThresholdNotifier.swift`
- Test: `Tests/GaugeCoreTests/ThresholdNotifierTests.swift`

**Interfaces:**
- Consumes: Task 1 models.
- Produces:
  ```swift
  public struct NotificationKey: Hashable, Codable, Sendable {
      public let providerID: String, bucketID: String, resetsAt: Date?
      public let threshold: Double
  }
  public struct PendingNotification: Sendable, Equatable {
      public let key: NotificationKey, title: String, body: String
  }
  public struct ThresholdNotifier: Sendable {
      public init(directory: URL)
      /// Pure: returns what should fire given current usage and already-fired keys.
      public static func evaluate(usage: [String: ProviderUsage],
                                  displayNames: [String: String],
                                  fired: Set<NotificationKey>,
                                  now: Date) -> [PendingNotification]
      public func loadFired() -> Set<NotificationKey>
      public func recordFired(_ keys: [NotificationKey], now: Date) throws
  }
  ```

`evaluate` is pure so every rule below is testable without `UNUserNotificationCenter`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func firesWarningWhenCrossingTwentyFivePercent()
@Test func firesOnlyMostSevereWhenBothThresholdsCrossedAtOnce() {
    // 0.35 → 0.08 in one interval produces exactly one notification, the critical one
}
@Test func doesNotRefireForSameWindow() {
    // same key already in `fired` → nothing returned
}
@Test func refiresAfterWindowRollsOver() {
    // identical provider/bucket/threshold but a later resetsAt → fires again
}
@Test func firesForBucketAlreadyLowAtFirstLaunch() {
    // fired set empty, fraction 0.08 → one critical notification
}
@Test func producesNoNotificationsForProviderWithNoUsage() {
    // a failed provider is absent from the dict → nothing fires
}
@Test func bodyIncludesPercentageAndResetTime() {
    #expect(n.body.contains("9%")); #expect(n.body.contains("41m"))
}
@Test func prunesFiredKeysWithPastResetTimes() throws
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement.** `evaluate` walks every bucket of every provider, picks the lowest threshold the fraction is below, builds the key, and skips it if present in `fired`. **Use `Severity.warningThreshold` and `Severity.criticalThreshold` from Task 1** — do not restate `0.25` / `0.10` here, so colours and notifications cannot drift apart. The caller passes only providers in `.ok`; a `.failed` provider is simply absent from the dictionary. Title is the display name plus bucket label; body is `"<pct>% left — resets in <relative>"`. Persist fired keys to `fired-notifications.json`; `recordFired` prunes entries whose `resetsAt` precedes `now`.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: threshold notification logic with per-window dedupe`

---

### Task 9: Usage coordinator

**Files:**
- Create: `Sources/GaugeCore/Coordinator/UsageCoordinator.swift`
- Test: `Tests/GaugeCoreTests/UsageCoordinatorTests.swift`

**Interfaces:**
- Consumes: everything from Tasks 1–8.
- Produces:
  ```swift
  public enum ProviderState: Sendable, Equatable {
      case ok(ProviderUsage)
      case failed(message: String, lastGood: ProviderUsage?)
  }
  @MainActor public final class UsageCoordinator: ObservableObject {
      @Published public private(set) var states: [String: ProviderState]
      @Published public private(set) var lastRefresh: Date?
      public init(adapters: [UsageAdapter], cache: UsageCache, sampleLog: SampleLog,
                  notifier: ThresholdNotifier, deliver: @escaping @Sendable ([PendingNotification]) async -> Void,
                  now: @escaping @Sendable () -> Date = Date.init)
      public func refresh() async
      public func refreshIfStale(olderThan: TimeInterval) async
  }
  ```

- [ ] **Step 1: Write the failing tests** — use stub adapters conforming to `UsageAdapter`; no process is ever launched.

```swift
@Test func oneFailingAdapterDoesNotPreventTheOtherRendering() async {
    // claude stub throws, antigravity stub succeeds
    #expect(coordinator.states["antigravity"] == .ok(...))
    if case .failed = coordinator.states["claude"]! {} else { Issue.record("expected failed") }
}
@Test func failedProviderCarriesLastGoodFromCache() async
@Test func failedProviderFiresNoNotifications() async
@Test func adaptersRunConcurrentlyNotSequentially() async {
    // two stubs that each sleep 200ms; total elapsed < 350ms
}
@Test func successfulRefreshAppendsSamplesAndPersistsCache() async
@Test func refreshIfStaleSkipsWhenDataIsFresh() async
@Test func refreshIfStaleRefreshesWhenDataIsOld() async
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement `refresh()`.** Run adapters in a `withTaskGroup` so they are concurrent. For each result: on success store `.ok` and collect samples; on throw store `.failed` with the cached last-good. After all complete, persist cache and samples, call `ThresholdNotifier.evaluate` with the fired set, hand results to `deliver`, and record them as fired.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: usage coordinator with per-provider isolation`

---

### Task 10: Theme and formatters

**Files:**
- Create: `Sources/GaugeCore/Formatters.swift` — `ResetFormatter`, pure Foundation, so it is unit-testable
- Create: `Sources/GaugeApp/Theme.swift` — SwiftUI-only, lives in the app target
- Test: `Tests/GaugeCoreTests/FormattersTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum ResetFormatter {
      public static func relative(_ date: Date?, now: Date) -> String?   // "in 2h 20m", "in 6d 22h", "now"
      public static func absolute(_ date: Date?) -> String?              // "1:10 AM", "Dec 25"
  }
  // Theme.swift (app target)
  enum Theme {
      static let claude: Color                 // #D97757
      static let antigravityStops: [Color]     // the five, in order
      static let warning: Color, critical: Color
      static func numberColor(for: Severity) -> Color
  }
  ```

- [ ] **Step 1: Write the failing tests**

```swift
@Test func formatsHoursAndMinutes()    // 2h20m ahead → "in 2h 20m"
@Test func formatsDaysAndHours()       // 6d22h ahead → "in 6d 22h"
@Test func formatsSubHour()            // 41m ahead → "in 41m"
@Test func rendersNowForPastDate() {   // Review Focus #5
    #expect(ResetFormatter.relative(now.addingTimeInterval(-10_000), now: now) == "now")
}
@Test func returnsNilForNilDate()
```

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement `ResetFormatter` in `Sources/GaugeCore/Formatters.swift`; implement `Theme` in `Sources/GaugeApp/Theme.swift`.** Theme colours must be built so the ring's centre hole uses a semantic background (`Color(nsColor: .windowBackgroundColor)` in the panel, `.clear` over the menu bar), never a hard-coded hex — see the spec's light/dark section.
- [ ] **Step 4: Run tests** — expected PASS.
- [ ] **Step 5: Commit** — `feat: reset formatters and theme`

---

### Task 11: Panel views

**Files:**
- Create: `Sources/GaugeApp/Views/RingView.swift`, `GradientBar.swift`, `BucketRow.swift`, `ProviderSection.swift`, `PanelView.swift`, `MenuBarLabel.swift`, `SettingsView.swift`
- Test: none automated — SwiftUI rendering is verified by `#Preview` and by Task 13's smoke run.

**Interfaces:**
- Consumes: Task 1 models, Task 10 `Theme` and `ResetFormatter`, Task 9 `ProviderState`.
- Produces: `PanelView(coordinator:)`, `MenuBarLabel(states:)`.

- [ ] **Step 1: Implement `RingView(fraction:provider:lineWidth:)`.** Claude draws a single-colour `.trim` arc in `Theme.claude`. Antigravity draws an `AngularGradient` whose stop angles are **multiplied by `fraction`**, so all five colours compress into the live arc. Both sit on a dim full-circle track.
- [ ] **Step 2: Implement `GradientBar(fraction:provider:)`.** Claude is a flat fill. Antigravity is a `LinearGradient` across the **full track width**, clipped to `fraction` — the inverse of the ring, per the spec.
- [ ] **Step 3: Implement `BucketRow`, `ProviderSection`, `PanelView`, `MenuBarLabel`, `SettingsView`.** `BucketRow` shows label, percentage coloured by `Theme.numberColor(for:)`, bar, and the reset line `"resets \(relative) · \(absolute)"`. `ProviderSection` renders a group heading per `BucketGroup` whose `name` is non-nil, and for `.failed` renders the error message plus `"last good \(relative) · …"`. `PanelView` is 300pt wide with a header carrying the `⟳` refresh button and a footer with `Updated Xm ago` / `Settings · Quit`. `MenuBarLabel` renders one 13pt ring plus the tightest percentage per provider, separated by `·`, with a grey ring and `—` for failed providers.
- [ ] **Step 4: Add `#Preview` blocks** for each view covering normal, low, and failed states, in both `.light` and `.dark` `colorScheme`.
- [ ] **Step 5: Verify it builds** — `swift build`. Expected: no errors.
- [ ] **Step 6: Commit** — `feat: panel and menu bar views`

---

### Task 12: App shell and system integration

**Files:**
- Create: `Sources/GaugeApp/GaugeApp.swift`
- Test: none automated; verified in Task 13.

**Interfaces:**
- Consumes: Task 9 `UsageCoordinator`, Task 11 views.

- [ ] **Step 1: Implement `@main struct GaugeApp: App`** with `MenuBarExtra { PanelView(...) } label: { MenuBarLabel(...) }` and `.menuBarExtraStyle(.window)`. Construct the coordinator with real adapters, resolving binaries via `BinaryResolver` with `UserDefaults` overrides.
- [ ] **Step 2: Wire the refresh triggers** — a 300s repeating timer, `refreshIfStale(olderThan: 60)` when the panel opens, the header button, and `NSWorkspace.shared.notificationCenter` observing `didWakeNotification`.
- [ ] **Step 3: Wire notification delivery** — request `UNUserNotificationCenter` authorisation on first launch; `deliver` posts one `UNNotificationRequest` per `PendingNotification` with an immediate trigger. If authorisation is denied, drop silently and surface the state in `SettingsView`.
- [ ] **Step 4: Wire launch-at-login** via `SMAppService.mainApp.register()` / `.unregister()` bound to the settings toggle.
- [ ] **Step 5: Verify it builds** — `swift build`. Expected: no errors.
- [ ] **Step 6: Commit** — `feat: app shell, timers, notifications, login item`

---

### Task 13: Bundle and end-to-end smoke test

**Files:**
- Create: `Scripts/bundle.sh`, `Resources/Info.plist`, `README.md`

- [ ] **Step 1: Write `Resources/Info.plist`** with `LSUIElement = true`, `CFBundleIdentifier`, `CFBundleName = Gauge`, and `NSHumanReadableCopyright`.
- [ ] **Step 2: Write `Scripts/bundle.sh`** — `swift build -c release`, assemble `Gauge.app/Contents/{MacOS,Resources}`, copy the binary and Info.plist, ad-hoc sign with `codesign --force --deep --sign -`.
- [ ] **Step 3: Run the full test suite** — `swift test`. Expected: all tests pass.
- [ ] **Step 4: Build and launch the bundle** — `bash Scripts/bundle.sh && open ./Gauge.app`. Confirm by observation: the menu bar item appears with two readings, the panel opens, both providers show real percentages matching `claude -p "/usage"` and `agy usage --json` run manually, and no Dock icon appears. **Launching from `open` rather than `swift run` is the point — it is the only way to catch the LaunchServices `PATH` problem.**
- [ ] **Step 5: Write `README.md`** — what it does, how to build, where settings live, and how to add a provider (conform to `UsageAdapter`, register in `GaugeApp`).
- [ ] **Step 6: Commit** — `feat: app bundle, smoke verification, README`
