# altSquare

A lightweight, native macOS window manager and window switcher combining Rectangle-style positioning with AltTab-style window switching—plus workflows that only work when both live in the same engine (like Snap + Pair and slot-based window stacking).

Built incrementally in Swift + AppKit using public macOS APIs (`AXUIElement`, `Carbon` hotkeys, `CGEventTap`, `ScreenCaptureKit`, `AppKit`).

See [FEATURES.md](./FEATURES.md) for the full feature inventory and incremental roadmap.

## Build, Test & Run

```bash
# Run geometry & coordinate unit tests (works with Command Line Tools only)
swift run AltSquareCoreTests

# Build and bundle build/AltSquare.app
./scripts/build-app.sh
open build/AltSquare.app
```

To see console logs directly in your terminal while testing:

```bash
./build/AltSquare.app/Contents/MacOS/AltSquare
```

## Keyboard Shortcuts (Step 2)

| Action | Shortcut |
| --- | --- |
| Left / Right / Top / Bottom Half | `Ctrl + Opt + ← / → / ↑ / ↓` |
| Maximize / Center | `Ctrl + Opt + Return` / `C` |
| First / Center / Last Third | `Ctrl + Opt + D / F / G` |
| First / Last Two Thirds | `Ctrl + Opt + E / T` |
| Quarters (TL / TR / BL / BR) | `Ctrl + Opt + U / I / J / K` |
| Previous / Next Display | `Ctrl + Opt + Cmd + ← / →` |
| Restore Previous Size | `Ctrl + Opt + Delete` |

*(Quit Rectangle while testing so both apps don't compete for the same shortcuts.)*
