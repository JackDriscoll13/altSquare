# altSquare

A lightweight, native macOS window manager and window switcher combining Rectangle-style positioning with AltTab-style window switching—plus workflows that only work when both live in the same engine (like Snap + Pair and slot-based window stacking).

Built incrementally in Swift + AppKit using public macOS APIs (`AXUIElement`, `CGEventTap`, `ScreenCaptureKit`, `AppKit`).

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

## Default Shortcuts, Screen Layouts, Window Throw & Switcher

All snap shortcuts, per-display **Screen Layouts** (**Halves** by default; enable **Fullscreen**, **Two-Thirds Left/Right**, **Thirds**, or **Quadrants** in **Settings… → Screen Layouts**), the Window Throw modifier, and the Switcher HUD style (**Horizontal Thumbnails**, **Vertical + Preview**, or **Compact List**) can be customized via the menu bar or **Settings…**.

With multiple monitors connected, zones are numbered continuously left-to-right across all displays (for example, `1` = Fullscreen on your laptop, `2` & `3` = Left/Right Halves on your external monitor).

| Action | Default Shortcut | Mouse / Drag |
| --- | --- | --- |
| Window Switcher (MRU HUD + Live Preview) | `Opt + Tab` (`1–9` Zones across displays, `←`/`→`, `F` Full, `S` Slot Stack, `Esc` cancel) | Hover to select, click `1–9` zone pills, `×`/`−` to close/minimize |
| Slot Stack Switcher (Same Slot Only) | `Opt + \`` (`Opt + Shift + \`` backwards) | — |
| Left / Previous Zone (current display) | `Cmd + Opt + ←` | `Cmd + Opt` + drag **left**, or titlebar drag + hold `Opt` |
| Right / Next Zone (current display) | `Cmd + Opt + →` | `Cmd + Opt` + drag **right**, or titlebar drag + hold `Opt` |
| Fullscreen | `Cmd + Opt + Return` | `Cmd + Opt` + drag **up**, or titlebar drag + hold `Opt` into menu bar |

*(Drag downward or stay near the click point to freely move the window without snapping. Quit AltTab while testing `Opt + Tab` so both apps don't intercept the same shortcut.)*

## Keeping Accessibility Permissions Across Rebuilds

Ad-hoc signed builds (`codesign -s -`) change their binary hash on every rebuild, which makes macOS revoke Accessibility permission even when the toggle still looks enabled in System Settings.

To stop macOS from resetting permissions on rebuild:
1. Open **Keychain Access** → **Certificate Assistant** → **Create a Certificate…**
2. Name it `AltSquare Dev`, Identity Type: **Self Signed Root**, Certificate Type: **Code Signing**.
3. Re-run `./scripts/build-app.sh` — it automatically detects `"AltSquare Dev"` and signs with it.
