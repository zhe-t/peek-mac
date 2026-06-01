---
name: peek-mac
version: 0.1.0
description: |
  Fast inspection of a running native macOS app. Captures a single window
  (multi-monitor safe) and dumps its accessibility tree with SwiftUI
  identifiers, coordinates, and values — in ~180ms. Use when iterating on
  a local Mac app and you need to "see" the current UI state without the
  slow osascript + screenshot + crop ritual. Use when asked to "peek at",
  "look at", "screenshot", or "inspect" a running Mac app.
allowed-tools:
  - Bash
  - Read
---

# /peek-mac — Inspect a running macOS app

Captures a window screenshot **and** dumps its accessibility tree for any
running native Mac app, identified by a substring of its name. Handles apps
on non-primary monitors. ~180ms steady-state.

## Usage from chat

When the user says "peek at <app>" or "look at the <app> window" or similar:

1. Run the combined inspector:
   ```bash
   ~/.claude/skills/peek-mac/bin/peek look "<app-needle>"
   ```
   Replace `<app-needle>` with a substring of the app's name (e.g. `ccmux`,
   `Xcode`, `Finder`). Add `--depth=N` to limit AX tree depth (default 10).

2. Read both artifacts back:
   ```
   Read /tmp/peek/shot.png
   Read /tmp/peek/tree.txt
   ```

3. Use the tree to find specific elements (button by `#identifier`, text by
   `value=`, etc.), and the screenshot for visual layout.

## Other subcommands

- `peek windows [needle]` — list on-screen windows with id/pid/owner/bounds.
  Useful when the app has multiple windows and you need to disambiguate.
- `peek shot <needle> [--method=screencapture|sck] [--out=path]` — screenshot
  only. `screencapture` is the default and fastest (~70ms).
- `peek tree <needle> [--depth=N]` — accessibility tree only (~80ms steady).
- `peek bench <needle>` — runs all methods 3× and prints timings.

## Prerequisites

- The app must be running and visible (not minimised).
- Accessibility permission for the terminal/Claude Code (System Settings →
  Privacy & Security → Accessibility) — needed for the AX tree.
- Screen Recording permission for the terminal/Claude Code — needed for the
  screenshot.

If a permission is missing, the AX tree will be empty (just `AXApplication`)
or the screenshot will be solid black. Tell the user to grant the permission
and restart the terminal.

## Notes

- The needle matches **owner name** with priority (exact > prefix > contains)
  before falling back to title match. `peek look ccmux` reliably hits the
  ccmux app even when other windows have "ccmux" in their title.
- Coordinates in the AX tree are in global screen space, so windows on
  monitors to the left of the primary display will have negative X values.
  This is correct, not a bug.
- The binary lives at `~/.claude/skills/peek-mac/bin/peek`. Source is next
  to it as `peek.swift`; rebuild with `swiftc -O peek.swift -o peek`.
