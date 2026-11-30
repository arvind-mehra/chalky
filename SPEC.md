# Chalky — v1 Spec

A tiny macOS menu bar app. One click opens a floating chalkboard that sits above every window, including full-screen apps. There is one infinite board, no files and no save button.

## Platform
- Swift with AppKit and SwiftUI, Xcode project, **macOS 14 Sonoma or later**.
- Menu bar only: no Dock icon (`LSUIElement`).
- Built and run locally. No signing or notarization.

## Opening and window behavior
- **Menu bar icon click** toggles the board. Right-click (or a menu) offers Settings and Quit.
- **Global hotkey** defaults to **⌥⌘G**, and you can change it in a small Settings window.
- **Esc** hides the board when no text is being edited.
- The board is a **floating panel** (`NSPanel`, level above full-screen apps, `canJoinAllSpaces` + `fullScreenAuxiliary`). It opens as a **square** (720pt, or 80% of the screen height if smaller). You can move and resize it, and it remembers its last size and position.
- It **stays visible on top** when you click into another app. Only the hotkey, Esc or the menu bar icon hides it.
- It opens on the screen where the cursor is.

## Canvas
- **Infinite, and grows as you fill it**: an empty board is exactly one screen and can't be scrolled. The board you can move around is the starting screen plus your drawings padded by half a screen on each side, so you can always scroll up to half a screen past your furthest drawing. Zooming out stops once the whole board is in view. Two-finger scroll pans, pinch or ⌘+scroll zooms, and the "back to start" button (⌘0) returns to the origin at 100%.
- **Helping lines**: a toolbar toggle (or G) shows a faint dotted square grid. It's every 40pt, with every 5th line a little stronger, drawn in board coordinates so drawings line up with it. Dots stay the same size on screen, and the grid thins out when zoomed far out. It's left out of copied images, and the on/off state is remembered.
- **Settings** lists every keyboard shortcut.
- Background is a **dark green chalkboard** with a fine sandpaper-like grit (densely packed grains lit from the top-left, each with a bright and a shadowed side, plus occasional glints) baked into the green, so the board keeps exactly the same overall color. A **Board texture** switch in Settings (on by default) turns it off for a plain, flat green, on screen and in copies and exports. The grain is fixed to the screen at one dot per device pixel, so it never zooms or pans. It shows in copied images. Default colors are tuned to show up on it.
- **Auto-persist silently**: the board is saved to Application Support as you draw and comes back on relaunch. Hiding never clears it.

## Tools
| Tool | Key | Notes |
|---|---|---|
| Select & move | V | Click or box-select. Move, resize and delete (⌫). |
| Pen | P | Freehand with smoothed strokes. |
| Chalk | C | Freehand chalk: a dry, grainy, slightly translucent stroke with ragged edges. Tiny grain holes let the board show through, using a pattern fixed to the board so overlapping strokes skip in the same spots. Thin chalk skips less, so it stays continuous. Haptic grain is a little grittier than the Pen. |
| Pixel eraser | E | Rubs out only the area it touches. Each item stores its own erase mask, so **the erasure moves with the item** and undo works. Like real chalk, erasing leaves a faint, smudged, dusty ghost of what was erased (about 3.5%, lightened toward chalk white), which also moves with the item. |
| Shapes | S | Line, arrow, rectangle, ellipse, triangle, with an outline/fill toggle. |
| Text | T | Click to place an editable text box. Uses the current color, and its size follows the thickness setting. |

- **Colors**: about 8 preset swatches (keys 1–8) plus a custom button that opens the macOS color picker.
- **Thickness**: a slider or about 5 presets, with `[` and `]` to step down and up.
- **Undo/redo**: ⌘Z / ⇧⌘Z, covering every action including clear.

## Toolbar
- A compact floating pill (about 450pt wide) at the top of the board, in four groups: **Tools** (select, pen, chalk, eraser, text, shapes ▾) | **Style** (color ▾, thickness ▾) | **History** (undo, redo, Rewind) | **View** (grid, back to start, ⋯).
- The ⋯ menu holds the less frequent actions: Copy Board as Image (⇧⌘C), Clear Board…, Settings & Shortcuts…
- ▾ buttons open small pickers: shapes has the 5 shapes plus the fill toggle; color has the 8 swatches plus Custom…; thickness has 5 line previews in the current color.

## Rewind (headline feature)
- **Every board comes with a time-lapse.** Every finished action is recorded: stroke, shape, text, eraser pass, move, resize, delete, edit, undo, redo, clear and restore. It's stored in `history.jsonl` next to the board, one line per action, holding only the items that changed.
- **Rewind** (toolbar clock button, or R) swaps the toolbar for a playback bar: play/pause (Space), a scrubber, ← → to skip, a speed menu (1×–64×; the default plays the whole session in about 15s), Export, Restore, and close (Esc). The board is read-only while rewinding, but you can still pan and zoom.
- Playback is a real time-lapse. Strokes draw themselves point by point, shapes grow, text types out and eraser passes wipe along their path. Idle time between actions is squeezed to at most 0.5s.
- **Export** a GIF (720px, 15fps, at most about 25s) or MP4 (H.264, 1280px, 30fps, at most about 45s). It's framed around everything ever drawn, at 16:9, square or 4:5 depending on the content, and holds the final board for 2s. A small "Chalky" watermark is on by default and can be turned off in the Export menu.
- **Restore** makes the board look like the chosen moment, as one undoable step.
- **Clear** (a red trash button on the Rewind bar, after a confirmation) drops the Rewind history and starts recording fresh. The drawings stay.

## Haptics (Force Touch trackpads)
- **Chalk grain:** while drawing, small taps at irregular spacing (every 10–18pt of travel) make the board feel like it has tooth. Taps follow distance, not speed, and are rate-limited so they never buzz.
- **Eraser:** a denser, rougher rub (every 5–9pt), plus a firmer bump the first time a pass touches each drawing.
- **Snapping:** with ⇧, a click each time a line or arrow locks into a new 45° angle, or when a shape's proportion lock engages.
- **Rewind:** scrubbing clicks once at each recorded step, like detents.
- On by default, with an on/off switch in Settings. macOS plays these only while a finger is on the trackpad.

## Export & transparency
- The Rewind **Export ▾** menu has: **Image (PNG)** of the moment shown (2048px), **GIF**, and **Video**, plus toggles for **Transparent background** and the **Chalky watermark**.
- **Transparent background** drops the green board and its texture, leaving only the drawings:
  - PNG keeps soft, anti-aliased edges.
  - GIF can only show pixels as fully see-through or fully solid, so edges are snapped at 50% and keep their true color (no dark fringe). Every frame clears the previous one, so moved or erased drawings never leave trails.
  - Video becomes **MOV (HEVC with transparency)**, because MP4/H.264 can't store transparency. It works in Keynote, Final Cut and most video editors. Note that X shows transparent GIFs and videos on a solid background.
- The ⋯ menu also has **Copy Transparent Image** (⌥⇧⌘C).

## Name & icon
- The app is called **Chalky**. It was renamed from Greenboard, which several other products already use. On first launch the board, Rewind history and settings carry over automatically.
- The app icon (`Resources/AppIcon.icns`, generated by `scripts/make-icon.swift`) is a slate chalkboard in a wooden frame, with a bold chalk loop and a stick of yellow chalk.
- The Rewind button uses the `memories` symbol: an arrow circling back around a play button.

## Extras
- **Clear board**: a trash button that asks for confirmation and can be undone.
- **Copy as image**: copies the visible area to the clipboard as PNG (⇧⌘C).
- **Keyboard shortcuts** for the tools, as listed above.

## Performance & footprint (v0.1.0, measured)
- **Download:** 1.7 MB zip or 2.1 MB DMG, universal (Apple Silicon + Intel), macOS 14+.
- **Memory:** about 21 MB in the menu bar with the board hidden (the drawing cache is freed while hidden), and about 43 MB with the board open.
- **Drawing cache** (`DrawingCache.swift`): finished drawings live in an offscreen layer. Changes repaint only what changed, panning shifts pixels and paints just the exposed strip, pinch-zoom previews the scaled layer and repaints sharp when the zoom settles, and live drawing repaints only a small rect around the pen. With 2,000 strokes: a window repaint takes about 9 ms and finishing a stroke 11–18 ms.
- **Rewind history** stores only what each step added or removed (the full z-order only when needed), so it grows linearly: 2,000 strokes is about 5 MB. Rewind keeps each item version once, plus id-only order snapshots every 40 steps: about 6 MB for 200 strokes and 26 MB for 2,000.
- Development checks: `--selftest` (debug builds), and `--profile` (release builds with `-DCHALKY_TESTS`).

## Distribution
- `scripts/release.sh` → `dist/`: universal app, zip, DMG (with an Applications link), SHA256SUMS, and a Homebrew cask filled in from `packaging/homebrew/chalky.rb.template`. Ad-hoc signed by default. `CHALKY_SIGN_ID` and `CHALKY_NOTARY_PROFILE` enable Developer ID signing and notarization.
- Version lives in `VERSION`. The build number is the git commit count.

## Out of scope (v1)
Multiple boards, export to file, layers, images, collaboration, launch at login, signed distribution.
