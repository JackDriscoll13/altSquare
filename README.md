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

## Zones, Layouts & Setups

- **Zone**: one rectangle on a screen that a window can fill. Zones are numbered `1–9`, left to right across all connected screens.
- **Layout**: how one screen is cut into zones. Six are built in: **Fullscreen**, **Halves** (the default), **Two-Thirds Left**, **Two-Thirds Right**, **Thirds**, and **Quadrants**. You can also save your own.
- **Setup**: the combination of screens connected right now, each with its own layout. altSquare remembers your layouts separately for every setup, so a laptop can use Halves on its own and Fullscreen when docked.

You never create a setup. Pick a layout for a screen and it is saved for whatever is plugged in; connect or disconnect a screen and altSquare switches to that setup's layouts. The first time a new combination appears, each screen starts on the layout it last had (or Halves if it is new).

For example, with a laptop on Fullscreen and an external monitor on Halves, `1` is the laptop and `2` and `3` are the monitor's left and right halves.

**Changing a layout**

- **Menu bar icon**: lists the connected screens with their current layout. Open a screen's submenu to pick another.
- **Settings… → Screen Layouts**: shows every remembered setup, including ones that are not connected. Select a setup to see its screens drawn to scale with their zone numbers, and use the menu under each screen to change its layout.

**Your own layouts**

**Settings… → Screen Layouts** lists every layout under **LAYOUTS**. Press **+** to save a new one; it starts as a copy of the layout picked in the list (Halves otherwise). Click a saved layout to edit it on the large outline:

- Drag a line between two columns to resize them. Lines land on whole percents and on exact thirds.
- **Add Column** cuts the selected column in two (the widest if none is selected); **Remove Column** gives a column's width to its neighbour.
- **Split Top/Bottom** cuts the selected column into a top and a bottom zone, and that line can be dragged too.

Zones always fill the screen with no gaps, and are numbered across the top row, then the bottom zones. A layout has at most nine zones, one per number key. Editing a layout changes it on every screen that uses it. Double-click a saved layout's name to rename it; right-click to delete it (screens using it go back to Halves).

Untick a layout, built in or your own, to leave it out of the layout menus. A screen already using it keeps it.

**Renaming a screen**

In **Settings… → Screen Layouts**, double-click the name under a screen (or right-click the screen and choose **Rename…**) and type a new one, such as "Laptop" or "Monitor". The name is used in the menu bar and in setup names ("Laptop + Monitor"), and stays with that screen in every setup. Clear the name to go back to the one macOS reports.

**Naming or forgetting a setup**

Right-click a setup in the list (or double-click its name) to rename it, for example "Desk". Without a name, a setup is called after its screens. **Forget Setup** removes a setup you no longer use, such as a projector you connected once; the setup that is connected now can't be forgotten.

## Default Shortcuts, Window Throw & Switcher

Snap shortcuts, the Window Throw modifier, and the Switcher HUD style (**Horizontal Thumbnails**, **Vertical + Preview**, or **Compact List**) can be changed in **Settings… → Shortcuts & Switcher**.

**Zone shortcuts** is off by default. Turn it on to enable and edit the previous/next zone shortcuts below. Turning it off keeps your assignments and leaves dragging and arrow keys inside the switcher unchanged.

| Action | Default Shortcut | Mouse / Drag |
| --- | --- | --- |
| Window Switcher (MRU HUD + Live Preview) | `Opt + Tab` (`1–9` Zones across displays, `←`/`→`, `F` Full, `S` Slot Stack, `Esc` cancel) | Hover to select, click `1–9` zone pills, `×`/`−` to close/minimize |
| Slot Stack Switcher (Same Slot Only) | `Opt + \`` (`Opt + Shift + \`` backwards) | — |
| Left / Previous Zone (current display) | `Cmd + Opt + ←` | `Cmd + Opt` + drag **left**, or titlebar drag + hold `Opt` |
| Right / Next Zone (current display) | `Cmd + Opt + →` | `Cmd + Opt` + drag **right**, or titlebar drag + hold `Opt` |
| Fullscreen | `Cmd + Opt + Return` | `Cmd + Opt` + drag **up**, or titlebar drag + hold `Opt` into menu bar |

*(Drag downward or stay near the click point to freely move the window without snapping. Quit AltTab while testing `Opt + Tab` so both apps don't intercept the same shortcut.)*


## Permissions

altSquare needs two macOS permissions. When one is missing, a row for it appears at the top of the menu bar dropdown:

- **Accessibility**: to move and focus windows and to listen for the shortcuts and drags.
- **Screen Recording**: for the live window thumbnails in the switcher. Everything else works without it.

## Keeping Permissions Across Rebuilds

Ad-hoc signed builds (`codesign -s -`) get a new signature on every rebuild, so macOS treats each one as a different app and drops both permissions, even when the toggles still look enabled in System Settings.

To stop that, sign every build with the same certificate:

1. Open **Keychain Access** → **Certificate Assistant** → **Create a Certificate…**
2. Name it `AltSquare Dev`, Identity Type: **Self Signed Root**, Certificate Type: **Code Signing**.
3. Re-run `./scripts/build-app.sh`. The output should say `with identity 'AltSquare Dev'`. You do not need to mark the certificate as trusted.
4. Grant Accessibility and Screen Recording once more. They now survive rebuilds.

If System Settings still shows a stale entry from an ad-hoc build, clear it and grant again:

```bash
tccutil reset Accessibility com.altsquare.app
tccutil reset ScreenCapture com.altsquare.app
```

Keep a single built copy of the app. Two copies with the same bundle id (for example in two checkouts) make it easy to grant permissions to one while running the other.
