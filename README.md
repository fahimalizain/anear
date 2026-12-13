# Anear

<img src="Assets/AppIcon.png" width="128" alt="Anear">

The mark is a rounded charcoal bar with a near-dot beside it.

Ambient first-person lines that appear near your cursor on macOS — like flavor
text from a first-person game, but for your desktop. **Work in progress.**

Anear is a menu-bar accessory: it runs Dock-less (no icon in the Dock), sits in
the menu bar, and eventually draws short lines in a small overlay next to the
cursor.

## Requirements

- macOS 14+

## Develop

```sh
swift test     # run the unit tests (placement, timing, lines, config store,
               # shuffle bag, scheduler, pause)
swift build    # build everything
swift format lint --strict --recursive --configuration .swift-format Sources Tests Package.swift  # style lint (CI runs the same command)
```

> **Command Line Tools only (no Xcode):** a local quirk of this setup — the
> CLT-only toolchain doesn't ship XCTest, and SwiftPM can't find Swift Testing
> on its own. It is not a package setting: CI (Xcode) runs plain `swift test`.
> If you hit it, point the compiler at the CLT framework and add the two rpaths
> the CLT framework needs at runtime:
>
> ```sh
> swift test \
>   -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
>   -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
>   -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
> ```

## Run

```sh
swift run Anear
```

or build a proper .app bundle (menu-bar item, `LSUIElement`, ad-hoc signed):

```sh
./make-app.sh
open build/Anear.app
```

Either way you get a menu-bar icon — the bar with the near-dot, dimmed
while paused — with **Pause**, **Preview**, **Config…**, **Start at
Login**, and **Quit** — no Dock icon. Hover the icon for the **Anear**
(or **Anear · paused**) tooltip. Under the countdown sits a read-only
**Noticed 7 of 10 this week** line. Every 8–20 minutes
of *active* time a scheduler deals the next line from a shuffle bag and
delivers it; it stays silent while you are idle past the configured activity
window, the screen is locked or asleep, the screensaver is running, secure
input is active, or the screen is being captured.

A line no longer appears beside the cursor. It lands at a chosen anchor —
**top-center** by default, on the screen with the pointer — with a small random
jitter, so it never arrives on the same pixel twice. The arrival is abrupt on
purpose: it springs past full size and settles, on a rotating accent tint, with
an optional system sound and a trackpad tap. The pill then **waits for a
press-and-hold** — 10 seconds by default — and while you hold, the words light
up left to right and a thin accent line fills underneath, so answering means
reading. A completed hold pops the pill away; a click, a release, or dragging
off is not an answer, and the progress springs back. A read-only weekly stats
line keeps score.

If the hold does not come within 20 seconds the screen dims (all screens, by
default) and the line is re-presented large and centered on its display as a
card. The dim asks for **twice** the hold (20 seconds by default), and only on
that card: pressing the
wash anywhere else just nudges the card and brightens its hint. A deadline
never cuts a hold in flight: if the dim or the pill comes due while you are
holding, it waits for you to finish or let go. It never traps
you — the dim lets go on its own after 60 seconds, needs no keyboard focus, and
if you walk away first the line closes quietly without counting against you.
**Pause** is a
submenu of five durations — **15 Minutes**, **1 Hour**,
**3 Hours**, **Today** (until midnight), and **Indefinitely**. Picking
one stops the cadence from that moment, ticks that option, and relabels
the parent **Paused** (never **Resume**); picking another replaces the
pause. Picking a duration also closes a line that is already on screen —
the pill and the dim, hold cut short — so nothing outlives the pause.
**Resume Now** ends it early, and a timed pause also expires on
its own — rolling a fresh 8–20 minute wait, not a line. **Indefinitely**
never expires by itself. The pause survives relaunch, deadline included.
**Preview** shows the next line from a shuffle bag
over your lines (the eight-line first-person starter pack until you edit
them) through the full delivery — placement, arrival, the press-and-hold, and
the dim — paused or not. Previews are never counted in the stats.

**Config…** opens a small window: placement (display, anchor, follow-cursor
for the legacy near-pointer anchor), arrival (sound with a **Play** sample,
haptic tap), the press-and-hold length (the dim asks for twice), escalation
(on/off, seconds before the dim, dim all screens or just the line's display),
the interval bounds ("Every [min] to [max] minutes"),
the activity window ("Only show if I've been active in the last [X] min"), the
hold used when escalation is off, the current lines one first-person line per
row, last week's noticing stats, and the config file path. **Preview** in the
window runs the draft line through the draft settings; **Preview dim** opens
the dim straight away to test escalation; **Save** parses the lines and
numbers, validates them, persists everything, then closes the window (Save
is explicit — closing the window via the red traffic light never saves).
Lines, interval, placement, arrival, hold, and escalation live in a real JSON
file at
`~/Library/Application Support/Anear/config.json` (pretty-printed, created
on first Save; the window shows its path and can reveal it in Finder).
Delivery outcomes live beside it in `attention.json` (the last 500 entries).
The pause state — a timed pause's deadline included — and the
start-at-login flag intentionally stay in UserDefaults: they are runtime
state, not config. The interval takes effect immediately on Save, and a
fresh countdown rolls from the new range.

**Start at Login** is a checkbox backed by `SMAppService.mainApp`: it is
turned **on by default** after first launch (the one-time registration is
attempted once and never retried) and can be toggled any time afterwards.
The login item only sticks when Anear runs as a proper app bundle —
`build/Anear.app` via `make-app.sh`, or an Anear.app copied to
`/Applications`. A raw `swift run Anear` process is not an app bundle and
cannot register a durable login item; the first-launch auto-enable also
only happens when Anear is launched as `Anear.app`, so `swift run` never
consumes the one-shot flag.

## Status

- [x] SPM package: `AnearCore` library + `Anear` executable
- [x] Cursor-overlay placement math (flips + clamping) and anchored placement
      (display + anchor + injectable jitter), unit tested
- [x] Attention-grabbing arrival: spring onset, rotating accent palette,
      optional system sound + trackpad tap, unit tested palette
- [x] Press-and-hold acknowledgement (read-along words + accent progress,
      twice as long on the dim and only on its card), timed dim escalation
      with a 60 s safety cap, Preview + Preview dim
- [x] Bounded attention log (`attention.json`) + last-7-days summary, unit
      tested with a unique temp file per test
- [x] Config store (JSON file) + shuffle bag (starter pack lines, no
      immediate repeat), unit tested
- [x] Presence-gated sparse scheduler (configurable activity window,
      idle/lock/screensaver/sleep/secure input aware) + sticky Pause submenu
      (five durations, auto-expiry), unit tested with a fake clock
- [x] Config window (placement, arrival, escalation, intervals, activity
      window, lines, stats, JSON file path, Save closes the window) + Start at
      Login (SMAppService, on by default after first launch)

## License

MIT
