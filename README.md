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

## Keyboard Shortcuts & Window Throw (Current)

| Action | Shortcut | Window Throw |
| --- | --- | --- |
| Left Half | `Ctrl + Opt + ←` | `Ctrl + Opt` + click & drag **left** on any window |
| Right Half | `Ctrl + Opt + →` | `Ctrl + Opt` + click & drag **right** on any window |
| Fullscreen | `Cmd + Opt + Return` | `Ctrl + Opt` + click & drag **up** on any window |

*(Drag back to center or down before releasing to cancel a Window Throw. Quit Rectangle while testing so both apps don't compete for the same shortcuts.)*

## Keeping Accessibility Permissions Across Rebuilds

Ad-hoc signed builds (`codesign -s -`) change their binary hash on every rebuild, which makes macOS revoke Accessibility permission even when the toggle still looks enabled in System Settings.

To stop macOS from resetting permissions on rebuild:
1. Open **Keychain Access** → **Certificate Assistant** → **Create a Certificate…**
2. Name it `AltSquare Dev`, Identity Type: **Self Signed Root**, Certificate Type: **Code Signing**.
3. Re-run `./scripts/build-app.sh` — it automatically detects `"AltSquare Dev"` and signs with it.
