# Chalky

**A floating chalkboard in your Mac's menu bar.** Press ⌥⌘G from any app, including full-screen ones, and a chalkboard appears on top. Sketch, explain, think. Press it again and it's gone. There's one infinite board and no files to manage: everything is kept automatically.

**Every board comes with a time-lapse.** Rewind replays how your board was drawn, stroke by stroke, and exports it as a GIF or video to share.

![A chalk drawing of a rocket lifting off, replayed stroke by stroke with Rewind](docs/rewind.gif)

## Features

- **Always on top**: floats over every app and Space, including full-screen apps. Lives in the menu bar, with no Dock icon.
- **Pen and Chalk**: a smooth pen, or real-feeling chalk with dry, grainy, ragged strokes.
- **Shapes and text**: line, arrow, rectangle, ellipse and triangle (fill optional, ⇧ to constrain), plus text in chalk-style lettering.
- **Pixel eraser** that leaves a faint chalk ghost, like a real board.
- **Rewind**: replay how the board was drawn, scrub through it, restore any moment, and export a **GIF**, **MP4** or **PNG**, optionally with a **transparent background**.
- **Haptics** on Force Touch trackpads: feel the chalk grain, the eraser and shape snapping.
- **Infinite board** that grows as you fill it, with pinch-zoom, a dotted helping-lines grid and a slate texture (switchable in Settings).
- **Private**: no account, no network. Everything stays on your Mac in `~/Library/Application Support/Chalky`.

## Install

Requires macOS 14 Sonoma or later, on an Apple Silicon or Intel Mac.

### Download

1. Download `Chalky-<version>.dmg` (or `.zip`) from the [Releases page](https://github.com/arvind-mehra/chalky/releases).
2. Drag **Chalky** into **Applications**.
3. **First launch:** Chalky isn't notarized by Apple yet, so macOS asks once:
   - Open Chalky. macOS says it can't verify it, so click **Done**.
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Chalky, then confirm.

   Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Chalky.app`

### Homebrew

```bash
brew install --cask arvind-mehra/tap/chalky
```

Homebrew installs the same app, so the **First launch** step above applies here too.

### Build from source

If you'd rather not run a downloaded app, build it yourself. Apps you build on your own Mac open without the first-launch prompt. You need Xcode 15 or later (or its command-line tools):

```bash
git clone https://github.com/arvind-mehra/chalky.git
cd chalky
./build.sh --run
```

This builds `build/Chalky.app` and opens it. Move it to Applications to keep it.

## Using it

| | |
|---|---|
| Show / hide the board | **⌥⌘G** (change it in Settings), or click the menu bar icon |
| Tools | **V** select · **P** pen · **C** chalk · **E** eraser · **T** text · **S** shapes |
| Style | **1–8** colors · **[ ]** thickness · **F** fill shapes |
| Rewind | **R** · Space to play or pause · ← → to skip · Esc to close |
| Copy the board | **⇧⌘C**, or **⌥⇧⌘C** with a transparent background |

The full list is in **Settings**: right-click the menu bar icon, or open **⋯ → Settings & Shortcuts**.

## Uninstall

Quit Chalky from its menu bar icon, delete `Chalky.app`, and optionally remove `~/Library/Application Support/Chalky` and `~/Library/Preferences/local.chalky.plist`.

## Support

If Chalky is useful to you, you can [buy me a coffee](https://buymeacoffee.com/arvindmehra) ☕

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to build, test and find your way around the code.

## License

MIT. See [LICENSE](LICENSE).
