# AGENTS.md

## What this is

Anear is a work-in-progress macOS 14+ menu-bar accessory that runs Dock-less
(no Dock icon) and delivers ambient first-person lines every 8–20 minutes of
*active* time: an abrupt, tinted pill on a configured anchor of a chosen
display, which has to be pressed and held to be acknowledged and escalates to
dimming the screens if it is not. It is an SPM package with two targets: the
`AnearCore` library (pure, AppKit-free logic) and the `Anear` executable (the
AppKit/SwiftUI app). For the human-facing product detail — preview, config
window, login item, the starter pack — read `README.md`. This file is the
operating manual for agents.

## Layout

- `Sources/AnearCore` — pure, AppKit-free, unit-tested
- `Sources/Anear` — AppKit/SwiftUI executable: menu, overlay, config window, presence
- `Tests/AnearCoreTests` — Swift Testing
- `build/Anear.app` — output of `./make-app.sh` (also the Start-at-Login target)

Do **not** put AppKit, SwiftUI, or Carbon in `AnearCore`. (`PresenceMonitor`
imports Carbon's `IsSecureEventInputEnabled` — that is why it lives in
`Sources/Anear`.)

## Commands

```sh
swift test
swift build
swift format lint --strict --recursive --configuration .swift-format Sources Tests Package.swift
./make-app.sh          # release .app at build/Anear.app
open build/Anear.app   # or ditto to /Applications
```

### `swift test` on this machine

This machine is Command Line Tools only (no Xcode). The CLT toolchain ships
no XCTest and SwiftPM cannot find Swift Testing on its own. **CI (Xcode) runs
plain `swift test`** — this is a local toolchain quirk, not a package
setting. Do not "fix" `Package.swift` to work around it. On this machine,
point the compiler at the CLT framework and add the two rpaths it needs:

```sh
swift test \
  -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
```

## Git workflow

`master` is protected by the **Protect master** ruleset; direct push is
disabled. The facts:

- Pull requests are required
- **Squash merge only** — `allow_merge_commit` and `allow_rebase_merge` are off
- Required checks: `test` and `lint` (must be green before merge)
- Linear history; no force-push; branches are deleted on merge
- 0 required approving reviews — CI is the gate

### Every change

1. `git fetch origin && git checkout master && git pull` — or
   `git reset --hard origin/master` if local master has leftover slice commits.
2. Branch from that: `feat/…`, `fix/…`, `docs/…`, `refactor/…`, `ci/…`.
   One **feature** per branch, not one commit per branch (a one-commit
   feature is one commit).
3. Push the branch. Never push `master`.
4. `gh pr create --base master`. The PR title is the squash-commit subject:
   Conventional Commits, same style as existing history
   (`feat(overlay): …`, `feat(app): …`).
5. Wait for `test` and `lint`: `gh pr checks --watch`.
6. `gh pr merge --squash --delete-branch`.
7. Update local master: `git fetch origin && git checkout master && git reset --hard origin/master`.

### Stacked / sequential features

Do not open a second PR whose commits sit on the first PR's unsquashed SHAs:
the squash rewrite makes those parent commits vanish. Merge the first PR,
update local master, then branch the next feature from the new
`origin/master`, cherry-picking onto it if needed.

Do not `git push origin master`. Do not merge with `--no-ff`. Do not amend
other people's commits.

## Commits

Conventional Commits. Types used here: `feat`, `fix`, `docs`, `refactor`,
`test`, `chore`, `ci`, `build`. Scopes that already appear: `app`, `overlay`,
`config`, `scheduler`, `lines`. One slice = one commit on the feature branch
is fine; the PR squash is what lands on master.

## Invariants agents must not break

- **Config vs runtime state.** Lines, interval bounds, the activity window,
  placement (display + anchor), arrival (sound, haptic), escalation, the
  acknowledgement hold, and `followCursor` live in
  `~/Library/Application Support/Anear/config.json` via `ConfigStore`. Pause
  and Start-at-Login stay in UserDefaults. The pause is persisted as an
  explicit state: running, indefinite, or an absolute wall-clock deadline.
  A relaunch mid-pause comes back paused, same deadline, same option ticked,
  and a deadline that passed while the app was closed reads as running. The
  legacy `anear.paused` bool must keep working: a stored `true` is an
  indefinite pause, and anything unreadable or half-written reads as
  **running**, never a stuck pause.
- **New JSON keys.** Existing files on disk must keep decoding. Add
  `decodeIfPresent` (or equivalent) with a safe default, and make enum-typed
  keys read an unknown raw value as their default instead of throwing. A failed
  decode drops the user onto the starter pack — that is a regression. Add a
  handwritten-JSON test without the new key (see `ConfigStoreTests`).
- **Scheduler semantics.** Idle (`isPresent == false`) *freezes* the leftover
  wait — no backlog after a long absence. Pause *discards* it; resume rolls a
  fresh interval. A timed pause **expiring** is a resume too: the tick runs
  the same `apply` as Resume Now, so expiry rolls a fresh interval and a line
  never fires at the moment a pause lapses. Do not collapse these.
- **Overlay must not activate the app.** The pill and the dim are
  non-activating panels that never become key; the Config window is the only
  place `NSApp.activate` runs. The pill is no longer click-through — pressing
  and holding it is the acknowledgement — but a press must never pull keyboard
  focus from the app underneath.
- **Acknowledgement is a hold, not a click.** `holdToAcknowledgeSeconds`
  (default 10, clamped 0.5…30) is the pill's hold; the dim asks for twice
  (`HoldSurface.multiplier`). On the dim the hold must be on the centered
  card: presses elsewhere on the wash only nudge (card shake, brighter hint).
  Releasing early or dragging off cancels and springs the progress back with
  no acknowledgement. `HoldGesture` owns the clock rules; the panel's
  `HoldTargetView` owns the mouse and runs a ~60 Hz timer only while a press
  is in flight, so a mouse-up outside the view still cancels.
- **A deadline never cuts a hold.** If the escalation deadline arrives while
  the pill is being held, `AttentionPolicy.decision` returns `.deferToHold`:
  completion acknowledges, a release escalates immediately if still due and
  still present. The dim's 60 s safety cap waits for a card press the same way
  (`AttentionPolicy.dimRelease`), re-checked from `dimEscalatedAt` when the
  press ends. Presence loss, pause, and capture still win immediately, and a
  completed hold logs `secondsToAcknowledge` to the completion instant.
- **Escalation never traps.** With escalation on, an unacknowledged line dims
  the screens (all of them by default) and re-presents the line large and
  centered on the target display; a press-and-hold on that card dismisses it,
  the 60 s safety cap releases it on its own, and no keyboard focus is needed.
  With escalation off the pill falls back to the `holdSeconds`
  hold-then-fade. The dim's panels sit at `.screenSaver` level with
  `.canJoinAllSpaces` + `.fullScreenAuxiliary`.
- **Screen changes mid-delivery re-place the pill and rebuild the dim.** A
  resolution switch, a monitor plug, a clamshell, or an arrangement change
  must not strand the line on a vanished display or leave the dim on stale
  frames. `OverlayController` observes
  `NSApplication.didChangeScreenParametersNotification` and coalesces bursts
  over ~0.25 s; the safety-cap clock, the escalation deadline, and the arrival
  are untouched (no re-sound, no new fade-in), and a press dropped by a
  rebuild is not logged.
- **Presence gates delivery, not just the countdown.** `activeWithinMinutes`
  (default 2) is the idle window `PresenceMonitor` compares against, and
  `SparseScheduler` still freezes while not present. A line waiting for a
  hold when presence goes away is closed quietly as `.away`
  (`AttentionPolicy`), never escalated; lock, sleep, screensaver, and idling
  past the window all end it, before or after the dim. Preview is exempt.
- **Capture and pause outrank escalation.** A pause dismisses the pill *and*
  the dim; a capture cuts both in one frame and keeps the dim from starting.
  Every panel re-applies `sharingType = .none` when it is ordered front.
- **Previews are never logged.** Menu Preview and both Config window previews
  run the full flow — the dim and the press-and-hold included — but write
  nothing to the attention log, and pause or presence never dismiss them.
- **Attention log.** `<App Support>/Anear/attention.json` via
  `AttentionStore`, bounded to the last 500 entries, pretty-printed like
  `config.json`. `.away` entries are left out of `shown` and the noticed
  counts. Its tests use a unique temp file per test, never the real path.
- **Status item is a glyph.** Never put a title on the status button. Paused
  state is `appearsDisabled` + tooltip `Anear · paused`. The leftover wait is
  a *disabled menu item* — `Next in 5m 15s` while running, `Paused` while
  paused indefinitely, `Paused · 42m left` while timed — never the button
  title. Pause is a *submenu* whose parent reads `Pause` / `Paused`; it never
  toggles to `Resume`. The ticked duration and the `Resume Now` entry (shown
  only while a pause is in effect) carry that state instead.
- **Preview ignores the pause.** The Preview item and the Config window's
  previews always deal and show a line on demand, paused or not, and they run
  the full escalation flow. That is deliberate — Preview is for checking your
  lines, not for the cadence.
- **Pausing dismisses a visible pill.** Choosing a duration cancels the
  remaining hold (or the dim) and starts the normal fade immediately, so a line
  already on screen does not outlive the pause. Resume and expiry do not touch
  the overlay.
- **AnearCore stays testable.** Placement (`OverlayGeometry`,
  `AnchorPlacement`), timing, scheduler, config, shuffle bag, countdown format,
  the accent palette, the escalation/presence policy, and the attention log
  are pure functions/types with tests. AppKit types stay in `Sources/Anear` and
  are generally untested.
- **ConfigStore tests** use a unique temp file per test. Never the real
  Application Support path.
- **`swift run` is not an app bundle.** Do not consume the one-shot login-item
  flag from a bare executable. `make-app.sh` / `Anear.app` only.
- **Style.** `.swift-format`, 4-space indent, 100-col. Prefer the existing
  slightly-long "why" comments over silent cleverness. No drive-by refactors.

## Where to look

- Delivery lifecycle (pill → hold → dim → outcome):
  `Sources/Anear/OverlayController.swift`
- Press-and-hold press handling: `Sources/Anear/HoldTargetView.swift`, the
  pure clock rules in `Sources/AnearCore/HoldGesture.swift`
- Pill content, arrival, accent tint: `Sources/Anear/OverlayPanel.swift`
- Dim panels per screen: `Sources/Anear/DimPanel.swift`
- Display choice → `NSScreen`, and stable display ids:
  `Sources/Anear/ScreenResolver.swift`
- Placement math: `Sources/AnearCore/OverlayGeometry.swift`,
  `Sources/AnearCore/AnchorPlacement.swift`
- Scheduler: `Sources/AnearCore/SparseScheduler.swift`
- Escalation/presence policy: `Sources/AnearCore/AttentionTimeline.swift`
- Attention log + weekly summary: `Sources/AnearCore/AttentionLog.swift`,
  `Sources/AnearCore/AttentionStore.swift`
- Accent palette: `Sources/AnearCore/PillPalette.swift`
- Pause state + persistence: `Sources/AnearCore/PauseState.swift`,
  `Sources/AnearCore/PauseStore.swift`
- Presence gate: `Sources/Anear/PresenceMonitor.swift`
- Config model + window: `Sources/Anear/ConfigWindow.swift`, `Sources/AnearCore/AnearConfig.swift`, `Sources/AnearCore/ConfigStore.swift`
- Menu, timer, wiring: `Sources/Anear/main.swift`
- Countdown string: `Sources/AnearCore/CountdownFormat.swift`
