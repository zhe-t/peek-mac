# peek-mac

Fast inspection of a running native macOS app. Captures a single window
(multi-monitor safe) and dumps its accessibility tree — SwiftUI identifiers,
coordinates, and values — in ~180ms.

Built for tight iteration on a local Mac app, where you need to "see" the
current UI state without the slow `osascript` + screenshot + crop ritual.

## Usage

```bash
bin/peek look "<app-needle>"
```

`<app-needle>` is any substring of the app's name (e.g. `ccmux`, `Xcode`,
`Finder`). This captures a screenshot and dumps the accessibility tree:

```
/tmp/peek/shot.png   # window screenshot
/tmp/peek/tree.txt   # accessibility tree
```

Add `--depth=N` to limit AX tree depth (default 10).

## Subcommands

| Command | Description |
| --- | --- |
| `peek look <needle>` | Screenshot + AX tree (the combined inspector) |
| `peek windows [needle]` | List on-screen windows with id/pid/owner/bounds |
| `peek shot <needle> [--method=screencapture\|sck] [--out=path]` | Screenshot only (~70ms) |
| `peek tree <needle> [--depth=N]` | Accessibility tree only (~80ms) |
| `peek bench <needle>` | Run all methods 3× and print timings |

The needle matches **owner name** first (exact > prefix > contains), then
falls back to window title.

## Prerequisites

- The app must be running and visible (not minimised).
- **Accessibility** permission for the terminal — needed for the AX tree.
- **Screen Recording** permission for the terminal — needed for the screenshot.

Grant both under System Settings → Privacy & Security, then restart the
terminal. If a permission is missing, the AX tree comes back empty (just
`AXApplication`) or the screenshot is solid black.

## Build

```bash
swiftc -O bin/peek.swift -o bin/peek
```

## Notes

- Coordinates in the AX tree are in global screen space. Windows on monitors
  to the left of the primary display will have negative X values — this is
  correct, not a bug.
