# Contributing to Chalky

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

Open an issue with:
- your macOS version and Mac (Apple Silicon or Intel)
- what you did, what you expected, and what happened
- a screenshot or screen recording if it's visual

## Building

You need macOS 14+ and Xcode 15 or later (or its command-line tools).

```bash
./build.sh --run      # builds build/Chalky.app for this Mac and opens it with the board shown
swift build           # debug build only (.build/debug/Chalky)
```

`build.sh` builds for your Mac's architecture only. Universal release builds are covered in [RELEASING.md](RELEASING.md).

Your saved board and Rewind history live in `~/Library/Application Support/Chalky`. Back them up first if you want to test on a clean board.

## Checks before a pull request

**Self-test.** It renders the board and exports headlessly and checks drawing, Rewind, exports, haptics, the chalk brush and the drawing cache. Run it on every change; every line should say `true`:

```bash
mkdir -p /tmp/chalky && swift build && .build/debug/Chalky --selftest /tmp/chalky/selftest.png
```

It also writes sample renders next to the output path (`selftest.png`, `chalk.png`, `rewind-sheet.png`, `settings.png` and others), which are worth a look after visual changes.

**Profiler.** For performance work, it reports memory, history size and redraw times for heavy boards (200 and 2,000 strokes). Use a release build, since debug timings are misleading:

```bash
swift build -c release -Xswiftc -DCHALKY_TESTS && .build/release/Chalky --profile
```

The self-test and profiler are compiled only into debug builds, or release builds with `-DCHALKY_TESTS`. They never ship in the app.

## Finding your way around

All the code is in `Sources/Chalky/`:

| File | What it does |
|---|---|
| `main.swift`, `AppDelegate.swift` | Launch, menu bar icon and menu, settings window, migration from the old name |
| `MenuBarIcon.swift` | The menu bar glyph, drawn in code |
| `BoardPanel.swift` | The floating window that sits over all apps and Spaces, show/hide, color panel |
| `CanvasView.swift` | The board: input, tools, pan/zoom, text editing, selection, live drawing |
| `BoardModel.swift` | Items (strokes, shapes, text), geometry, hit-testing, drawing, eraser and chalk ghost, chalk brush |
| `BoardStore.swift` | Board state, undo/redo, tool settings, silent saving |
| `DrawingCache.swift` | Offscreen cache of finished drawings; repaints only what changed |
| `History.swift` | Rewind's recording (append-only `history.jsonl`) and playback timeline |
| `Rewind.swift` | Rewind controls, PNG/GIF/MP4/MOV export, transparent export |
| `ToolbarView.swift` | The SwiftUI toolbar, pickers and Rewind bar |
| `ChalkTexture.swift` | Board texture (sandpaper grit) and chalk-brush grain |
| `Haptics.swift` | Force Touch trackpad feedback |
| `HotKey.swift` | Global hotkey, settings and the shortcut list |
| `SelfTest*.swift` | Self-test and profiler (development builds only) |

Other files:
- `scripts/make-icon.swift`: regenerates `Resources/AppIcon.icns`
- `scripts/make-app.sh`: assembles the `.app` bundle
- `scripts/release.sh`: builds a release (see [RELEASING.md](RELEASING.md))
- `SPEC.md`: what the app does and why, feature by feature

## Guidelines

- Keep it light: the app should use well under 50 MB with the board open, and drawing must stay smooth on heavy boards. Run the profiler if you touch drawing, history or Rewind.
- Saved boards and history must keep loading after your change. New fields in saved data should be optional.
- Everything stays local: no network, accounts or analytics.
- Match the existing style. If you add a shortcut, add it to the list in `HotKey.swift`, then update `SPEC.md` when behaviour changes.

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
