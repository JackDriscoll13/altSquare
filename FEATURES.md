# altSquare — Feature Inventory & Incremental Roadmap

## Next Up

The original roadmap below (Steps 0–6) is built. This is the working list of what comes next, as of 2026-12-10, in the order it was written down rather than a committed priority order.

1. **Make the Shortcuts & Switcher settings tab better.** The Screen Layouts tab was reworked; this one has not been, and it now sits in an 800-wide window it was not designed for.
2. **Fix and polish the switcher's window tiles.**
   - Buggy when apps are opened or closed while it is in use.
   - Minimized apps do not work.
   - The UI for clicking the zone numbers in the switcher is bad.
3. **"The switcher itself should be able…"** This item was left unfinished when the list was written. Fill it in before starting on it.
4. **Separate on/off toggles for the two halves of the app:** the layout (snapping) functionality, and the AltTab functionality (`Opt + Tab` opening the switcher). A user should be able to run either one without the other.
5. **Hotkey settings that are clean, adjustable, simple and clear.** They are not today.

Items 1 and 5 overlap: the hotkey controls live on the Shortcuts & Switcher tab.

**Still to verify by hand**

- Switching between setups live when a screen is plugged in or unplugged.
- How the Shortcuts & Switcher tab looks at the 800-point window width.

---

## Target Environment & Constraints

- **App / Repo:** `altSquare`
- **Platform:** macOS (tested on macOS 26.3, Apple Silicon, Swift 6.3)
- **Display focus:** 27" monitor (single or multi-display)
- **macOS Spaces:** Not used — keeps the app 100% on public macOS APIs (no fragile private `SkyLight`/`CGS` Space hacks)
- **Permissions required:**
  - **Accessibility** (`AXUIElement`, global `CGEventTap` / hotkeys) — for reading/moving/resizing/focusing windows and detecting drags/clicks
  - **Screen Recording** (`ScreenCaptureKit` / `SCScreenshotManager`) — for live window preview thumbnails in the switcher

---

## Full Hypothesized Feature List

### 1. AltTab (+ Pro)

**Core Window Switching**
- Intercept `Opt+Tab` / `Cmd+Tab` to show a HUD of open windows (not just apps) — `Easy–Medium`
- MRU (most-recently-used) window ordering (tracking focus history cleanly) — `Medium`
- Switch to / raise & focus selected window (including unminimizing or unhiding) — `Easy–Medium`
- Window previews / live thumbnails (`ScreenCaptureKit`) — `Medium–Hard`
- Icon + title list mode (no live thumbnails) — `Easy`
- Show windows from other macOS Spaces & switch Spaces when selected (private `SkyLight`/`CGS` APIs) — `Hard / Fragile` *(out of scope — Spaces not used)*
- Multi-monitor filtering (all monitors vs. active monitor vs. mouse monitor) — `Easy`
- App-scoped switching (e.g. `Opt+~` for windows of current app only) — `Easy`

**Actions Inside the Switcher**
- Quick actions while HUD is open (close `W`, minimize `M`, hide `H`, quit app `Q`, fullscreen) — `Easy`
- Type-to-search / fuzzy filter by app name or window title *(Pro)* — `Easy`
- Multiple trigger shortcuts with different filter profiles *(Pro)* — `Easy`

**Polish / Customization**
- Appearance themes, thumbnail auto-sizing, hiding menubar/dock/system windows *(partly Pro)* — `Easy–Medium`
- Blacklist specific apps — `Easy`

### 2. Rectangle (+ Pro)

**Basic Positioning (Free Rectangle)**
- Keyboard shortcuts for standard snaps (left/right half, thirds, two-thirds, quarters, top/bottom half, maximize, almost maximize, center) — `Easy`
- Repeated-press cycling (e.g. pressing Left Half again cycles `1/2 → 2/3 → 1/3`) — `Easy`
- Move window to next / previous display — `Easy`
- Restore previous size/position (undo last snap) — `Easy`
- Drag-to-screen-edge snapping (with translucent preview footprint) — `Medium`
- App-specific AX quirks handling (Electron/Chrome/Safari/Finder resizing edge cases, `AXEnhancedUserInterface` toggle) — `Medium`

**Mouse / Cursor Workflows (Rectangle Pro)**
- Window Throw: hold modifier + click to snap the window into a target zone — `Medium`
- Cursor-based drag / resize anywhere on window (modifier + move mouse without grabbing titlebar/border) — `Medium`
- Snap on drag with custom footprint zones (e.g. thirds/sixths along screen edges) — `Medium`

**Multi-Window / Workspace Features (Rectangle Pro)**
- App Layouts: save & restore preset arrangements of multiple apps/windows (optionally launching closed apps) — `Medium`
- Auto-restore layouts on display connect/disconnect — `Medium`
- Todo / Pinned Sidebar Mode: reserve a fixed strip on one side of the screen for one app — `Easy–Medium`
- Window Stashing: tuck a window off screen edge and reveal on hover — `Medium–Hard`
- Custom sizes & positions (arbitrary % or pixel rects) — `Easy`
- Pin window / keep-on-top or group-raise — `Hard / Fragile`

### 3. Combined-App Features (Only Possible Together)

- **Snap + Pair ("Snap Assist"):** Throw/snap window A to one side → immediately pop up the switcher to pick window B for the opposite side.
- **Window-slot stacking:** Throw multiple windows into the same zone (e.g. right 1/3) and switch only among windows parked in that zone.
- **Action-from-switcher** *(future idea)*: Pick a window in the switcher and snap/throw it directly into a zone without focusing it first.

---

## Planned Scope (Incremental Roadmap)

### Selected Features

**Window Positioning**
1. Keyboard shortcuts for snapping (halves, thirds, two-thirds, quarters, maximize, center)
2. Drag-to-screen-edge snapping (with translucent preview footprint)
3. App-specific AX quirks handling (`AXEnhancedUserInterface`, retry sequencing for Electron/Chromium/Safari)
4. Window Throw (hold modifier + click)

**Window Switching**
5. Intercept `Opt+Tab` / `Cmd+Tab` to show a HUD of open windows (not just apps)
6. MRU (most-recently-used) window ordering
7. Switch to / raise & focus selected window (including unminimizing and unhiding)
8. Window previews / live thumbnails (`ScreenCaptureKit`)

**Combined Workflows**
9. **Snap + Pair ("Snap Assist"):** Snap/throw window A to one side → immediately open switcher to pick window B for the complementary zone
10. **Window-slot stacking:** Park multiple windows in the same zone and cycle/switch only among windows stacked in that slot

### Incremental Build Order

Build one small working slice at a time, testing on real windows before moving to the next:

- **Step 0 — Repo & Spec:** Feature inventory, roadmap, and public GitHub repo (`altSquare`).
- **Step 1 — Barebones Menu Bar Shell + AX Probe:** Minimal Swift menu bar `.app`, Accessibility permission prompt, and a debug action that reads the focused window's app name, title, and frame.
- **Step 2 — Keyboard Snapping + AX Quirks:** Core window-frame math (`NSScreen.visibleFrame`), global hotkeys for snapping (left/right half, thirds, quarters, maximize, center), and app-specific AX workarounds.
- **Step 3 — AltTab Switcher (No Thumbnails Yet):** `Opt+Tab` event tap, MRU window tracker, simple floating HUD with app icon + window title, and raise/focus/unminimize/unhide.
- **Step 4 — Live Thumbnails (`ScreenCaptureKit`):** Add Screen Recording permission flow and live window preview capture into the switcher HUD.
- **Step 5 — Drag-to-Edge Snapping + Window Throw:** Translucent snap-zone preview overlay, drag-to-screen-edge snapping, and modifier + click Window Throw.
- **Step 6 — Combined Workflows:** Wire positioning and switching together for **Snap + Pair** and **Window-slot stacking**.
