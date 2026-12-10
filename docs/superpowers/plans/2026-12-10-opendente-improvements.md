# OpenDente Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the friction found while auditing and installing OpenDente (useless root helper, sudo to upgrade it, manual release steps), close the test gaps left by the bug-fix pass, and add a few small user-facing features.

**Architecture:** Every task builds on existing seams: `HelperInstaller` / `HelperStatusMonitor` for helper lifecycle, `MonthlyFullChargeService` + `MonthlyFullChargeControl` for temporary full charge, `LocalActivityStore` for history export, `AppSettings` for preferences. No new targets and no new dependencies.

**Tech Stack:** Swift 6 (strict concurrency minimal), SwiftUI/AppKit, ServiceManagement (`SMAppService`), XCTest + Swift Testing, XcodeGen (`project.yml`), Python 3 for `scripts/`.

**Spec:** the improvement list in this conversation (ideas 1-8) and the audit findings. No separate spec file.

## Global Constraints

- Deployment target macOS 14.0; Swift 6.0.
- Tests: `xcodebuild test -project OpenDente.xcodeproj -scheme OpenDente -destination 'platform=macOS' -only-testing:<Target>[/<Suite>]`. Targets: `OpenDenteTests`, `OpenDenteHelperTests`.
- **Do not edit Swift files with the LSP-backed edit tool**: it format-on-writes whole files (~950 lines of noise seen). Edit with a script or `sed`, then check `git diff --stat` shows only the intended lines.
- Native charging uses private PowerUI; never write to it from tests (use the existing `NativeLimitMock`).
- Helper protocol (`Shared/HelperProtocol.swift`) and `HelperConstants.helperVersion` ("1.4.0") do not change in this plan.
- User-visible strings go through `L10n.tr` and need entries in both `OpenDente/Resources/en.lproj` and `es.lproj` `Localizable.strings` (a test checks tables are complete).
- One commit per task; commit only the files the task touched.

## Review Focus

- User has the helper registered AND a native-capable Mac (this Mac): task 2 must unregister once, not on every launch, and never while an SMC override may be active.
- Helper restart (task 3) while charging is inhibited: the new helper starts with `recoveryRequired` from its state file and must not leave charging off.
- Travel mode (task 6) started with monthly full charge disabled, then app quit mid-cycle: the journal restores the previous policy at next launch.
- Unplug during travel mode: cycle cancels and restores the limit (existing `evaluate` branch), no stuck 100 %.
- CSV export (task 7) of a store with damaged records or zero minutes: valid file with header only.

---

### Task 1: Local release script

**Files:**
- Create: `scripts/release-local.sh`
- Test: manual dry run (script prints plan, changes nothing with `--dry-run`)

**Interfaces:**
- Produces: `scripts/release-local.sh --build <N> [--dry-run]`; env `OPENDENTE_TEAM` (default `8N8C242NG4`) and `OPENDENTE_IDENTITY` (SHA-1 of the Apple Development cert, required).

- [ ] **Step 1:** Write the script (bash, `set -euo pipefail`): refuse if `git status --porcelain` is non-empty; `xcodebuild build` Release into `/tmp/od-build` with `DEVELOPMENT_TEAM`, `CURRENT_PROJECT_VERSION=<N>`, `CODE_SIGN_STYLE=Manual`, `CODE_SIGN_IDENTITY=$OPENDENTE_IDENTITY`; verify `codesign --verify --deep --strict`; refuse if `<N>` is not greater than the installed `CFBundleVersion`.
- [ ] **Step 2:** Without `--dry-run`: `osascript` quit, `ditto` to `/Applications/.OpenDente-stage.app`, atomic swap via `MacSystem().swap` imported from `scripts/install-local.py` (register the module in `sys.modules` first; set `PYTHONDONTWRITEBYTECODE=1`), move the old bundle to `~/OpenDente-backups/OpenDente-build<old>.app`, reopen the app.
- [ ] **Step 3:** Print the one remaining root step: `sudo launchctl kickstart -k system/com.opendente.helper` (until task 3 lands).
- [ ] **Step 4:** Run `scripts/release-local.sh --build 99 --dry-run`. Expected: prints the steps, exits 0, `/Applications` untouched (`stat` mtime unchanged).
- [ ] **Step 5:** Commit `scripts/release-local.sh`.

### Task 2: Do not keep a helper that a native Mac does not need

**Files:**
- Modify: `OpenDente/App/AppDelegate.swift` (`checkHelperStatus`, ~L312-340)
- Modify: `OpenDente/Services/HelperInstaller.swift`
- Modify: `OpenDente/Views/SettingsView.swift` (helper section, ~L280)
- Test: `OpenDenteTests/HelperInstallPolicyTests.swift` (new, Swift Testing)

**Interfaces:**
- Produces: `enum HelperInstallPolicy { static func action(status: SMAppService.Status, usingNative: Bool, nativeConfirmed: Bool, ownsSMCGate: Bool) -> Action }` with `enum Action { case none, register, unregister }`, in `OpenDente/Services/HelperInstaller.swift`.
- Produces: `ChargingManager.nativeControlConfirmed: Bool` (read-only, exposes `nativeSupportConfirmed`) and `ChargingManager.ownsSMCGateForPolicy: Bool` (`ownsSMCChargingGate || ownsSMCDischargeGate || dischargeMayBeActive`).

- [ ] **Step 1:** Write failing tests with exact assertions: `.notRegistered` + native → `.none`; `.notRegistered` + not native → `.register`; `.enabled` + native + `ownsSMCGate == false` → `.unregister`; `.enabled` + native + `ownsSMCGate == true` → `.none`; `.enabled` + not native → `.none`; `.requiresApproval` → `.none` in all cases.
- [ ] **Step 2:** Run `-only-testing:OpenDenteTests/HelperInstallPolicyTests`. Expected: FAIL (type missing).
- [ ] **Step 3:** Implement `HelperInstallPolicy.action`; make `AppDelegate.checkHelperStatus` switch on it. `.unregister` uses `try await SMAppService.daemon(plistName:).unregister()` in a `Task`, logs the outcome and sets `charging.isHelperInstalled = false` after success.
- [ ] **Step 4:** In `SettingsView`, hide only the `HelperStatusPanel` (keep the "Install Helper" action and note, so a user can still fall back to SMC) when the helper is not installed and native is active.
- [ ] **Step 5:** Run the new suite plus `HelperStatusMonitorTests` and `NativeChargingManagerTests`. Expected: PASS.
- [ ] **Step 6:** Commit.

### Task 3: "Restart helper" without sudo

**Files:**
- Modify: `OpenDente/Services/HelperInstaller.swift`
- Modify: `OpenDente/Views/HelperStatusPanel.swift`
- Test: `OpenDenteTests/HelperRestartTests.swift` (new)

**Interfaces:**
- Consumes: `HelperInstaller.status`, `ChargingControl.resetToDefaults`.
- Produces: `protocol HelperRegistering { var status: SMAppService.Status { get }; func register() throws; func unregister() async throws }` and `@MainActor func restartHelper(using service: HelperRegistering, reset: () async -> Bool) async -> HelperRestartResult` with `enum HelperRestartResult { case restarted, resetFailed, unregisterFailed(String), registerFailed(String), needsApproval }`.

- [ ] **Step 1:** Failing tests with a fake `HelperRegistering`: success order is reset → unregister → register → `.restarted`; `reset` returning false → `.resetFailed` and **no** unregister call; register leaving status `.requiresApproval` → `.needsApproval`; unregister throwing → `.unregisterFailed`.
- [ ] **Step 2:** Run it. Expected: FAIL.
- [ ] **Step 3:** Implement `restartHelper`; the real `HelperRegistering` wraps `SMAppService.daemon(plistName: HelperConstants.launchdPlistName)`. Spike first (document result in the commit message): confirm on a Mac that unregister+register from the app relaunches the daemon from the current bundle without a password prompt. If it needs approval, keep `.needsApproval` handling and stop.
- [ ] **Step 4:** Add a "Restart Helper" button in `HelperStatusPanel` that calls it, disables itself while running, and shows the result string via `L10n.tr` (add both languages).
- [ ] **Step 5:** Run `OpenDenteTests`. Expected: PASS. Commit.
- [ ] **Step 6:** Update the final message of `release-local.sh` to point at the button; keep the sudo line as fallback.

### Task 4: Test seam for sleep-settings sync (closes audit #1 test gap)

**Files:**
- Modify: `OpenDente/Services/ChargingManager.swift` (`syncSleepSettingsWithHelper`, ~L322), `OpenDente/Services/HelperClient.swift`
- Test: `OpenDenteTests/NativeChargingManagerTests.swift`

**Interfaces:**
- Produces: `protocol SleepSettingsSyncing { func syncSleepSettings(stopChargingWhenSleeping: Bool, sleepLEDColor: UInt8) }`; `HelperClient` conforms; `ChargingManager.init(... sleepSync: SleepSettingsSyncing? = nil)` defaulting to `helper as? SleepSettingsSyncing`.

- [ ] **Step 1:** Failing test `nativeHandoffClearsHelperSleepPolicy`: manager with `helperVersion = "1.4.0"`, a recording `SleepSettingsSyncing`, `settings.stopChargingWhenSleeping = true`; start SMC path, then native read succeeds with the same limit as the app. Assert the last recorded call is `(stopChargingWhenSleeping: false, sleepLEDColor: 0xFF)`.
- [ ] **Step 2:** Run it. Expected: FAIL (initializer parameter missing).
- [ ] **Step 3:** Add the protocol and parameter; replace the `helper as? HelperClient` cast in `syncSleepSettingsWithHelper` with the injected value, keeping the version gate.
- [ ] **Step 4:** Run `NativeChargingManagerTests` and `ChargingManagerTests`. Expected: PASS. Commit.

### Task 5: Incremental history refresh (finishes audit #8)

**Files:**
- Modify: `OpenDente/Services/LocalActivityRecorder.swift`, `OpenDente/Views/HistoryTab.swift`
- Test: `OpenDenteTests/LocalActivityTests.swift`

**Interfaces:**
- Produces: `LocalActivityRecorder.lastAppendedMinute: BatteryHistoryMinute?` (`@Published private(set)`), set when a minute append succeeds.

- [ ] **Step 1:** Measure first: add a throwaway timing around `HistoryTab` reload with a 30-day store (43 200 minutes). If a reload is under 100 ms, stop and record "not worth it" in the plan; skip steps 2-5.
- [ ] **Step 2:** Failing test `appendingAMinutePublishesItWithoutRereadingTheStore`: recorder with a counting store wrapper; after one minute flush, `lastAppendedMinute?.timestamp` equals the flushed minute and the store's `history(since:)` call count is unchanged.
- [ ] **Step 3:** Implement; `HistoryTab` appends `lastAppendedMinute` to its in-memory series when the visible window ends at "now", and still does a full reload on `historyRevision` bumps from clear/retention.
- [ ] **Step 4:** Run `LocalActivityTests` and `HistoryChartPresentationTests`. Expected: PASS.
- [ ] **Step 5:** Commit.

### Task 6: Travel mode (one-shot full charge)

**Files:**
- Modify: `OpenDente/Services/MonthlyFullChargeService.swift`, `OpenDente/Views/PopoverView.swift`
- Test: `OpenDenteTests/MonthlyFullChargeServiceTests.swift`

**Interfaces:**
- Consumes: `MonthlyFullChargeControl.beginTemporaryFullCharge(expectedPolicy:)`, `canStart`, `policyReady()`, `beginCycle()` (private).
- Produces: `@MainActor func startNow(_ state: BatteryState) -> Bool` on `MonthlyFullChargeService`: true only when plugged in, `policyReady()`, `availability == .available` and no cycle is active; it calls `beginCycle()` and does not touch `nextChargeDate` or `enabled`.

- [ ] **Step 1:** Failing tests: `startNowBeginsOneCycleAndLeavesScheduleAlone` (monthly disabled, plugged, available → returns true, journal has a cycle, `settings.monthlyFullChargeNextDate` unchanged); `startNowRefusesOnBattery` (false, no cycle); `startNowRefusesWhenCycleActive`; `unplugCancelsAndRestoresPreviousPolicy` (evaluate unplugged state → status `.cancelled`, fake control saw restore).
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement `startNow`. The existing `evaluate` already finishes/cancels any cycle whether or not `enabled`.
- [ ] **Step 4:** Popover: "Charge to 100 % now" button shown only when `startNow` would succeed (`availability == .available`, plugged, native active); during a cycle it becomes "Cancel" calling `cancel()`.
- [ ] **Step 5:** Run `MonthlyFullChargeServiceTests` and `NativeChargingManagerTests`. Expected: PASS. Commit.

### Task 7: CSV export and Shortcuts actions

**Files:**
- Modify: `OpenDente/Services/LocalActivityStore.swift` (add next to `exportHistory`, ~L178), `OpenDente/Views/SettingsView.swift` (history export UI)
- Create: `OpenDente/Intents/OpenDenteIntents.swift`
- Test: `OpenDenteTests/LocalActivityTests.swift`, `OpenDenteTests/OpenDenteIntentsTests.swift` (new)

**Interfaces:**
- Produces: `LocalActivityStore.exportHistoryCSV(to destination: URL, now: Date = Date()) throws`; header row is `timestamp,onAC,limit,readingCount` plus one column per `HistoryMetric` (the minute's average; `BatteryHistoryMinute` stores metrics in dictionaries), one row per minute, UTC ISO-8601 timestamps, same atomic temp-file-then-rename pattern as `exportHistory`.
- Produces: App Intents `SetChargeLimitIntent(limit: Int)` and `ChargeToFullNowIntent`, both thin wrappers over `ChargingManager.setChargeLimit(_:)` and `MonthlyFullChargeService.startNow(_:)`; each returns a dialog with the failure text when the call returns false.

- [ ] **Step 1:** Failing tests: `csvExportHasHeaderAndOneRowPerMinute` (3 minutes → 4 lines; first line equals the header); `csvExportOfEmptyStoreIsHeaderOnly`; `csvExportMatchesJSONMinuteCount` (same store, both exports, equal counts).
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement the CSV export reusing `visitMinutes`; add an "Export CSV…" button next to the JSON one.
- [ ] **Step 4:** Intents test: `SetChargeLimitIntent(limit: 85)` against a fake manager calls `setChargeLimit(85)` once and returns success; a refused limit returns the manager's error text. Implement the intents with `import AppIntents` (macOS 13+, within the 14 floor); no new entitlements.
- [ ] **Step 5:** Run `LocalActivityTests` and `OpenDenteIntentsTests`. Expected: PASS. Commit.

### Task 8: Scheduled charge limit (build only after a decision)

**Decision gate:** do not start without the owner confirming the use case. Draft below.

**Files:**
- Create: `OpenDente/Models/ChargeLimitSchedule.swift`
- Modify: `OpenDente/Models/AppSettings.swift`, `OpenDente/Services/ChargingManager.swift`, `OpenDente/Views/SettingsView.swift`
- Test: `OpenDenteTests/ChargeLimitScheduleTests.swift` (new)

**Interfaces:**
- Produces: `struct ChargeLimitSchedule: Codable, Equatable { var rules: [Rule] }`, `ChargeLimitRule { weekdays: Set<Int>; startMinute: Int; endMinute: Int; limit: Int }` (wall-clock minutes of day; DST-safe), and `func limit(at date: Date, calendar: Calendar) -> Int?` (nil = no rule matches, keep the habitual limit).

- [ ] **Step 1:** Failing tests: rule spanning midnight (22:00-06:00) matches 23:30 and 05:00, not 07:00; weekday filter; overlapping rules resolve to the higher limit; DST day (`America/New_York`, 2026-03-08) still returns the rule limit at 03:30.
- [ ] **Step 2:** Implement `limit(at:calendar:)`; persist under `AppSettings` key `chargeLimitSchedule`; unknown or malformed JSON decodes to an empty schedule (never resets other settings).
- [ ] **Step 3:** `ChargingManager` applies the scheduled limit through the existing `setChargeLimit` path, only while no temporary override or monthly cycle is active, and never overwrites the habitual `settings.chargeLimit`.
- [ ] **Step 4:** Run `ChargeLimitScheduleTests` and `NativeChargingManagerTests`. Commit.

### Task 9: "Plugged in at the limit for N hours" notice (build only after a decision)

**Decision gate:** needs real usage evidence that it is wanted; skip otherwise.

**Files:**
- Modify: `OpenDente/Services/NotificationService.swift` (`Event`, `isEnabled` switch ~L175), `OpenDente/Models/AppSettings.swift`
- Test: `OpenDenteTests/NotificationServiceTests.swift`

**Interfaces:**
- Produces: `NotificationService.Event.longPlugged` (enabled by `settings.notifyLongPlugged`, default `false`) and `settings.longPluggedHours: Int` (default 12, clamped 1...72).

- [ ] **Step 1:** Failing tests: no event at 11 h 59 m; one event at 12 h 00 m; no second event until unplug and re-plug.
- [ ] **Step 2:** Implement using the existing mode-change hook (`.paused` entered and still plugged); add both-language strings.
- [ ] **Step 3:** Run `NotificationServiceTests`. Commit.

---

## Self-Review

- **Coverage:** ideas 1→task 2, 2→task 3, 3→task 6, 4→task 8, 5→task 9, 6→task 7, 7→tasks 4-5, 8→task 1. All covered; tasks 8 and 9 are gated.
- **Findings during planning that change the idea list:** `AppDelegate.checkHelperStatus` already refuses to *register* the helper when native is active; the real gap is the helper that was registered earlier (this Mac), which is why task 2 adds *unregister*.
- **Unverified assumption:** task 3 depends on `SMAppService` allowing unregister+register without a prompt; step 3 is a spike with a stop condition.
- **Order and dependencies:** 1, 2, 3 are independent. 6 must precede 7's intent. 4 and 5 are independent. 8 and 9 wait on a decision.
