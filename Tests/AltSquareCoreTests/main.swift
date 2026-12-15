import AltSquareCore
import CoreGraphics
import Foundation

// Minimal zero-dependency test harness so unit tests run with just macOS Command Line Tools.
private nonisolated(unsafe) var passedCount = 0
private nonisolated(unsafe) var failedCount = 0

private func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    _ message: String = "",
    file: String = #fileID,
    line: Int = #line
) {
    if actual == expected {
        passedCount += 1
    } else {
        failedCount += 1
        print("FAIL [\(file):\(line)] \(message): expected \(expected), got \(actual)")
    }
}

private func run(_ name: String, _ block: () -> Void) {
    let beforeFailures = failedCount
    block()
    if failedCount == beforeFailures {
        print("PASS: \(name)")
    }
}

// Mirrors a real MacBook (primary) + offset 27" monitor (to the right, extending into negative AX Y).
let primaryHeight: CGFloat = 982
let laptopDisplay = DisplayInfo(
    id: "laptop",
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: CGRect(x: 0, y: 37, width: 1512, height: 945)
)
let monitor27 = DisplayInfo(
    id: "monitor-27",
    frame: CGRect(x: 1512, y: -458, width: 2560, height: 1440),
    visibleFrame: CGRect(x: 1512, y: -433, width: 2560, height: 1415)
)

run("Cocoa to AX conversion handles offset secondary display with negative Y") {
    let cocoaVisible27 = CGRect(x: 1512, y: 0, width: 2560, height: 1415)
    let axVisible27 = CoordinateConverter.cocoaToAX(cocoaVisible27, primaryScreenHeight: primaryHeight)

    expectEqual(axVisible27, CGRect(x: 1512, y: -433, width: 2560, height: 1415), "cocoaToAX")

    let roundTripped = CoordinateConverter.axToCocoa(axVisible27, primaryScreenHeight: primaryHeight)
    expectEqual(roundTripped, cocoaVisible27, "axToCocoa round-trip")
}

run("Display detection picks display with greatest overlap") {
    let windowOn27 = CGRect(x: 1539, y: -380, width: 2533, height: 1404)
    expectEqual(SnapGeometry.display(containing: windowOn27, in: [laptopDisplay, monitor27]), monitor27)

    let windowMostlyLaptop = CGRect(x: 1200, y: 100, width: 400, height: 500)
    expectEqual(SnapGeometry.display(containing: windowMostlyLaptop, in: [laptopDisplay, monitor27]), laptopDisplay)
}

run("Left and right halves tile flush with zero gap or overlap on negative-Y 27-inch display") {
    let visible = monitor27.visibleFrame

    let left = SnapGeometry.targetFrame(for: .leftHalf, in: visible)
    let right = SnapGeometry.targetFrame(for: .rightHalf, in: visible)

    expectEqual(left.minX, visible.minX)
    expectEqual(left.maxX, right.minX)
    expectEqual(right.maxX, visible.maxX)
    expectEqual(left.width + right.width, visible.width)
    expectEqual(left.minY, -433)
    expectEqual(left.height, visible.height)
    expectEqual(right.minY, -433)
    expectEqual(right.height, visible.height)

    let full = SnapGeometry.targetFrame(for: .fullscreen, in: visible)
    expectEqual(full, visible, "fullscreen fills visibleFrame")
}

run("Clamp keeps window inside visible bounds if app enforces larger minimum width") {
    let visible = monitor27.visibleFrame
    let overflowing = CGRect(x: 2792, y: -433, width: 1400, height: 1415)
    let clamped = SnapGeometry.clampFrame(overflowing, inside: visible)
    expectEqual(clamped.maxX, visible.maxX)
    expectEqual(clamped.minY, visible.minY)
}

run("ThrowGesture classifies left, right, up, dead zone, and downward cancel in AX coordinates") {
    let origin = CGPoint(x: 2000, y: -100)

    // Inside dead zone -> nil
    expectEqual(ThrowGesture.action(from: origin, to: CGPoint(x: 2015, y: -105)), nil, "dead zone")

    // Left / Right drags
    expectEqual(ThrowGesture.action(from: origin, to: CGPoint(x: 1940, y: -90)), .leftHalf, "drag left")
    expectEqual(ThrowGesture.action(from: origin, to: CGPoint(x: 2060, y: -110)), .rightHalf, "drag right")

    // Up drag (negative Y in AX coords) -> fullscreen
    expectEqual(ThrowGesture.action(from: origin, to: CGPoint(x: 2010, y: -160)), .fullscreen, "drag up")

    // Down drag (positive Y in AX coords) -> cancel (nil)
    expectEqual(ThrowGesture.action(from: origin, to: CGPoint(x: 2005, y: -40)), nil, "drag down cancels")
}

run("Zone shortcuts are opt-in and keep their bindings while disabled") {
    var bindings = ShortcutBindings.defaults
    let modifiers: ModifierFlags = [.command, .option]
    expectEqual(bindings.action(matching: KeyShortcut.leftArrowKeyCode, modifiers: modifiers), nil)
    expectEqual(bindings.action(matching: KeyShortcut.rightArrowKeyCode, modifiers: modifiers), nil)
    bindings.zoneShortcutsEnabled = true
    let data = try! JSONEncoder().encode(bindings)
    bindings = try! JSONDecoder().decode(ShortcutBindings.self, from: data)
    expectEqual(bindings.action(matching: KeyShortcut.leftArrowKeyCode, modifiers: modifiers), .leftHalf)
    expectEqual(bindings.action(matching: KeyShortcut.rightArrowKeyCode, modifiers: modifiers), .rightHalf)
    let custom = KeyShortcut(keyCode: 12, modifiers: [.control])
    bindings = bindings.updating(shortcut: custom, for: .leftHalf)
    bindings.zoneShortcutsEnabled = false
    expectEqual(bindings.action(matching: 12, modifiers: [.control]), nil)
    bindings.zoneShortcutsEnabled = true
    expectEqual(bindings.action(matching: 12, modifiers: [.control]), .leftHalf)
}

run("ShortcutBindings defaults use Cmd+Opt, support Keypad Enter, resolve conflicts, and round-trip JSON") {
    let defaults = ShortcutBindings.defaults
    expectEqual(defaults.throwModifier, .commandOption)
    expectEqual(defaults.shortcut(for: .leftHalf)?.displayString, "⌥⌘←")
    expectEqual(defaults.shortcut(for: .rightHalf)?.displayString, "⌥⌘→")
    expectEqual(defaults.shortcut(for: .fullscreen)?.displayString, "⌥⌘↩")

    // Matches both Return (36) and Keypad Enter (76)
    expectEqual(defaults.action(matching: KeyShortcut.returnKeyCode, modifiers: [.command, .option]), .fullscreen)
    expectEqual(defaults.action(matching: KeyShortcut.keypadEnterKeyCode, modifiers: [.command, .option]), .fullscreen)

    // Rebinding Fullscreen to Opt+Return clears conflict if later assigned elsewhere
    let optReturn = KeyShortcut(keyCode: KeyShortcut.returnKeyCode, modifiers: [.option])
    let updated = defaults.updating(shortcut: optReturn, for: .fullscreen)
    expectEqual(updated.shortcut(for: .fullscreen)?.displayString, "⌥↩")
    expectEqual(updated.action(matching: KeyShortcut.returnKeyCode, modifiers: [.option]), .fullscreen)

    // Assigning Left Half's shortcut to Right Half clears Left Half so bindings stay unique
    let leftShortcut = defaults.shortcut(for: .leftHalf)!
    let reassigned = defaults.updating(shortcut: leftShortcut, for: .rightHalf)
    expectEqual(reassigned.shortcut(for: .leftHalf), nil, "conflicting binding cleared")
    expectEqual(reassigned.shortcut(for: .rightHalf), leftShortcut)

    // JSON persistence round-trip
    let encoded = try! JSONEncoder().encode(updated)
    let decoded = try! JSONDecoder().decode(ShortcutBindings.self, from: encoded)
    expectEqual(decoded, updated, "JSON round-trip")
}

run("SwitcherState opens on index 1, wraps cleanly, and supports commit/cancel") {
    let w0 = SwitcherItem(id: "w0", pid: 10, windowID: 100, appName: "Chrome", title: "GitHub", isMinimized: false, isHidden: false)
    let w1 = SwitcherItem(id: "w1", pid: 20, windowID: 200, appName: "Terminal", title: "zsh", isMinimized: false, isHidden: false)
    let w2 = SwitcherItem(id: "w2", pid: 10, windowID: 101, appName: "Chrome", title: "Docs", isMinimized: true, isHidden: false)

    var state = SwitcherState()
    expectEqual(state.open(with: []), false, "empty list stays closed")
    expectEqual(state.isVisible, false)

    expectEqual(state.open(with: [w0, w1, w2]), true)
    expectEqual(state.selectedItem, w1, "defaults to previous window (index 1)")

    state.selectNext()
    expectEqual(state.selectedItem, w2)
    state.selectNext()
    expectEqual(state.selectedItem, w0, "wraps to start")
    state.selectPrevious()
    expectEqual(state.selectedItem, w2, "wraps to end")

    let committed = state.commit()
    expectEqual(committed, w2)
    expectEqual(state.isVisible, false)

    // Backwards open selects last item
    expectEqual(state.open(with: [w0, w1, w2], backwards: true), true)
    expectEqual(state.selectedItem, w2)
    state.cancel()
    expectEqual(state.selectedItem, nil)
}

run("MRUOrder puts on-screen windows in Z-order ahead of minimized/hidden windows") {
    let a = SwitcherItem(id: "a", pid: 1, windowID: 1, appName: "Chrome", title: "Front", isMinimized: false, isHidden: false)
    let b = SwitcherItem(id: "b", pid: 2, windowID: 2, appName: "Notes", title: "Second", isMinimized: false, isHidden: false)
    let c = SwitcherItem(id: "c", pid: 3, windowID: 3, appName: "Slack", title: "MinimizedRecent", isMinimized: true, isHidden: false)
    let d = SwitcherItem(id: "d", pid: 4, windowID: 4, appName: "Mail", title: "HiddenOlder", isMinimized: false, isHidden: true)

    let ordered = MRUOrder.sort([
        MRUOrder.SortInput(item: d, zOrderIndex: nil, mruSequence: 2),
        MRUOrder.SortInput(item: b, zOrderIndex: 1, mruSequence: 5),
        MRUOrder.SortInput(item: c, zOrderIndex: nil, mruSequence: 10),
        MRUOrder.SortInput(item: a, zOrderIndex: 0, mruSequence: 8),
    ])

    expectEqual(ordered.map(\.id), ["a", "b", "c", "d"])
}

run("SwitcherLayout persists cleanly and SwitcherGridMetrics computes compact responsive grids") {
    var bindings = ShortcutBindings.defaults
    expectEqual(bindings.switcherLayout, .horizontalThumbnails)
    bindings.switcherLayout = .verticalWithPreview
    let data = try! JSONEncoder().encode(bindings)
    let decoded = try! JSONDecoder().decode(ShortcutBindings.self, from: data)
    expectEqual(decoded.switcherLayout, .verticalWithPreview)

    // Backward-compatible decoding when switcherLayout key is absent
    let legacyJSON = #"{"snapShortcuts":[],"throwModifier":"commandOption"}"#.data(using: .utf8)!
    let legacyDecoded = try! JSONDecoder().decode(ShortcutBindings.self, from: legacyJSON)
    expectEqual(legacyDecoded.switcherLayout, .horizontalThumbnails, "defaults when absent")

    // Grid shrinks to item count when few windows are open
    let smallGrid = SwitcherGridMetrics.compute(
        itemCount: 3,
        maxAvailableWidth: 1400,
        cardWidth: 210,
        spacing: 10,
        outerPadding: 14
    )
    expectEqual(smallGrid, SwitcherGridMetrics(columns: 3, totalRows: 1, visibleRows: 1))

    // Grid wraps and caps visible rows when many windows are open
    let largeGrid = SwitcherGridMetrics.compute(
        itemCount: 20,
        maxAvailableWidth: 1400,
        cardWidth: 210,
        spacing: 10,
        outerPadding: 14,
        maxColumns: 5,
        maxVisibleRows: 3
    )
    expectEqual(largeGrid, SwitcherGridMetrics(columns: 5, totalRows: 4, visibleRows: 3))
}

run("WindowSlotClassifier identifies Left/Right/Fullscreen/Floating per display with Terminal tolerance") {
    let displays = [laptopDisplay, monitor27]

    let left27 = SnapGeometry.targetFrame(for: .leftHalf, in: monitor27.visibleFrame)
    let right27 = SnapGeometry.targetFrame(for: .rightHalf, in: monitor27.visibleFrame)
    let full27 = SnapGeometry.targetFrame(for: .fullscreen, in: monitor27.visibleFrame)
    let leftLaptop = SnapGeometry.targetFrame(for: .leftHalf, in: laptopDisplay.visibleFrame)

    let leftZone = ScreenLayout.halves.zones[0]
    let rightZone = ScreenLayout.halves.zones[1]

    // Exact snaps on negative-Y 27" monitor
    expectEqual(
        WindowSlotClassifier.classify(frame: left27, in: displays, layout: .halves),
        WindowSlotLocation(displayID: monitor27.id, slot: .zone(leftZone))
    )
    expectEqual(
        WindowSlotClassifier.classify(frame: right27, in: displays, layout: .halves),
        WindowSlotLocation(displayID: monitor27.id, slot: .zone(rightZone))
    )
    expectEqual(
        WindowSlotClassifier.classify(frame: full27, in: displays, layout: .halves),
        WindowSlotLocation(displayID: monitor27.id, slot: .fullscreen)
    )

    // Terminal-style window slightly shorter than visibleFrame height still matches Right Half
    let terminalRight = CGRect(x: right27.minX, y: right27.minY, width: right27.width, height: right27.height - 18)
    expectEqual(
        WindowSlotClassifier.classify(frame: terminalRight, in: displays, layout: .halves),
        WindowSlotLocation(displayID: monitor27.id, slot: .zone(rightZone)),
        "character-cell height tolerance"
    )

    // Floating centered window
    let floating = CGRect(x: 1900, y: -200, width: 900, height: 700)
    expectEqual(
        WindowSlotClassifier.classify(frame: floating, in: displays, layout: .halves),
        WindowSlotLocation(displayID: monitor27.id, slot: .floating)
    )

    // Filtering isolates per-display slots (Left Half on laptop != Left Half on 27")
    let slotLeft27 = WindowSlotLocation(displayID: monitor27.id, slot: .zone(leftZone))
    let slotRight27 = WindowSlotLocation(displayID: monitor27.id, slot: .zone(rightZone))
    let slotLeftLaptop = WindowSlotClassifier.classify(frame: leftLaptop, in: displays, layout: .halves)!

    let items = [
        SwitcherItem(id: "editor", pid: 1, windowID: 1, appName: "Editor", title: "Code", isMinimized: false, isHidden: false, slotLocation: slotLeft27),
        SwitcherItem(id: "chrome", pid: 2, windowID: 2, appName: "Chrome", title: "Docs", isMinimized: false, isHidden: false, slotLocation: slotRight27),
        SwitcherItem(id: "term", pid: 3, windowID: 3, appName: "Terminal", title: "zsh", isMinimized: false, isHidden: false, slotLocation: slotRight27),
        SwitcherItem(id: "slack", pid: 4, windowID: 4, appName: "Slack", title: "Chat", isMinimized: true, isHidden: false, slotLocation: slotRight27),
        SwitcherItem(id: "notes", pid: 5, windowID: 5, appName: "Notes", title: "Laptop", isMinimized: false, isHidden: false, slotLocation: slotLeftLaptop),
    ]

    let rightStack = WindowSlotClassifier.windows(in: slotRight27, from: items)
    expectEqual(rightStack.map(\.id), ["chrome", "term"], "excludes minimized & other slots/displays")

    // Thirds layout classification
    let centerThird = ScreenLayout.thirds.zones[1]
    let centerFrame = centerThird.frame(in: monitor27.visibleFrame)
    expectEqual(
        WindowSlotClassifier.classify(frame: centerFrame, in: displays, layout: .thirds),
        WindowSlotLocation(displayID: monitor27.id, slot: .zone(centerThird)),
        "classifies center third"
    )
}

run("HoverActivationGate ignores resting cursor until movement threshold, and SwitcherState.remove keeps selection valid") {
    var gate = HoverActivationGate(anchor: CGPoint(x: 500, y: 500), threshold: 6)
    expectEqual(gate.checkActivation(at: CGPoint(x: 500, y: 500)), false, "stationary cursor ignored")
    expectEqual(gate.checkActivation(at: CGPoint(x: 503, y: 502)), false, "sub-threshold jitter ignored")
    expectEqual(gate.checkActivation(at: CGPoint(x: 506, y: 500)), true, "armed at threshold")
    expectEqual(gate.checkActivation(at: CGPoint(x: 500, y: 500)), true, "stays armed once triggered")

    gate.reset(anchor: CGPoint(x: 600, y: 600))
    expectEqual(gate.checkActivation(at: CGPoint(x: 601, y: 601)), false, "disarmed after reset")

    let w0 = SwitcherItem(id: "w0", pid: 1, windowID: 1, appName: "A", title: "0", isMinimized: false, isHidden: false)
    let w1 = SwitcherItem(id: "w1", pid: 2, windowID: 2, appName: "B", title: "1", isMinimized: false, isHidden: false)
    let w2 = SwitcherItem(id: "w2", pid: 3, windowID: 3, appName: "C", title: "2", isMinimized: false, isHidden: false)

    var state = SwitcherState()
    state.open(with: [w0, w1, w2]) // selects w1 (index 1)
    expectEqual(state.remove(id: "w0"), true)
    expectEqual(state.selectedItem, w1, "removing item before selection preserves selection")
    expectEqual(state.remove(id: "w2"), true)
    expectEqual(state.selectedItem, w1)
    expectEqual(state.remove(id: "w1"), false, "removing last item closes switcher")
    expectEqual(state.isVisible, false)
}

run("Built-in layout zones tile flush, DragSnapZone hit-tests all presets, and LayoutNavigation cycles 3+ zones") {
    let visible = monitor27.visibleFrame // x: 1512..4072 (w=2560, not divisible by 3), y: -433..982

    // Thirds tile flush with zero gaps or overlaps on 2560px width
    let thirds = ScreenLayout.thirds.zones.map { $0.frame(in: visible) }
    expectEqual(thirds[0].minX, visible.minX)
    expectEqual(thirds[0].maxX, thirds[1].minX, "third 0->1 flush")
    expectEqual(thirds[1].maxX, thirds[2].minX, "third 1->2 flush")
    expectEqual(thirds[2].maxX, visible.maxX)
    expectEqual(thirds[0].width + thirds[1].width + thirds[2].width, visible.width)

    // Quadrants tile flush 2x2
    let quads = ScreenLayout.quadrants.zones.map { $0.frame(in: visible) }
    expectEqual(quads[0].maxX, quads[1].minX)
    expectEqual(quads[0].maxY, quads[2].minY)
    expectEqual(quads[3].maxX, visible.maxX)
    expectEqual(quads[3].maxY, visible.maxY)

    // DragSnapZone on Halves stays Left/Right near titlebars and uses menu bar for Fullscreen
    expectEqual(DragSnapZone.target(for: CGPoint(x: 1700, y: -420), in: visible, layout: .halves), .zone(ScreenLayout.halves.zones[0]))
    expectEqual(DragSnapZone.target(for: CGPoint(x: 3800, y: -420), in: visible, layout: .halves), .zone(ScreenLayout.halves.zones[1]))
    expectEqual(DragSnapZone.target(for: CGPoint(x: 2500, y: -445), in: visible, layout: .halves), .fullscreen)

    // DragSnapZone on Quadrants hits bottom-right accurately
    expectEqual(DragSnapZone.target(for: CGPoint(x: 3600, y: 700), in: visible, layout: .quadrants), .zone(ScreenLayout.quadrants.zones[3]))

    // LayoutNavigation on 3-zone Thirds cycles forward/backward
    let t0 = ScreenLayout.thirds.zones[0]
    let t1 = ScreenLayout.thirds.zones[1]
    let t2 = ScreenLayout.thirds.zones[2]
    expectEqual(LayoutNavigation.resolveTarget(for: .rightHalf, currentFrame: t0.frame(in: visible), in: visible, layout: .thirds), .zone(t1))
    expectEqual(LayoutNavigation.resolveTarget(for: .rightHalf, currentFrame: t1.frame(in: visible), in: visible, layout: .thirds), .zone(t2))
    expectEqual(LayoutNavigation.resolveTarget(for: .rightHalf, currentFrame: t2.frame(in: visible), in: visible, layout: .thirds), .zone(t0), "wraps around")
    expectEqual(LayoutNavigation.resolveTarget(for: .leftHalf, currentFrame: t0.frame(in: visible), in: visible, layout: .thirds), .zone(t2), "wraps backward")
}

run("WorkspaceZoneMap numbers zones continuously across displays left-to-right (e.g. 1=Laptop Full, 2-3=27in Halves)") {
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [
        ConnectedScreen(id: laptopDisplay.id, name: "Laptop"),
        ConnectedScreen(id: monitor27.id, name: "Monitor"),
    ])
    cfg = cfg.settingScreenLayout(.fullscreen, forDisplayID: laptopDisplay.id)
    cfg = cfg.settingScreenLayout(.halves, forDisplayID: monitor27.id)

    expectEqual(cfg.screenLayout(forDisplayID: laptopDisplay.id), .fullscreen)
    expectEqual(cfg.screenLayout(forDisplayID: monitor27.id), .halves)

    // Pass displays out of order to verify deterministic left-to-right numbering
    let zones = WorkspaceZoneMap.build(displays: [monitor27, laptopDisplay]) { display in
        cfg.screenLayout(forDisplayID: display.id)
    }

    expectEqual(zones.count, 3)
    expectEqual(zones[0].globalNumber, 1)
    expectEqual(zones[0].display.id, laptopDisplay.id)
    expectEqual(zones[0].zone.id, "fullscreen")

    expectEqual(zones[1].globalNumber, 2)
    expectEqual(zones[1].display.id, monitor27.id)
    expectEqual(zones[1].zone.id, "leftHalf")

    expectEqual(zones[2].globalNumber, 3)
    expectEqual(zones[2].display.id, monitor27.id)
    expectEqual(zones[2].zone.id, "rightHalf")

    expectEqual(WorkspaceZoneMap.numberRangeLabel(for: laptopDisplay.id, in: zones), "1")
    expectEqual(WorkspaceZoneMap.numberRangeLabel(for: monitor27.id, in: zones), "2–3")

    // Unplugging 27" monitor collapses smoothly to just laptop's Zone 1
    cfg = cfg.enteringSetup(screens: [ConnectedScreen(id: laptopDisplay.id, name: "Laptop")])
    let laptopOnly = WorkspaceZoneMap.build(displays: [laptopDisplay]) { display in
        cfg.screenLayout(forDisplayID: display.id)
    }
    expectEqual(laptopOnly.count, 1)
    expectEqual(laptopOnly[0].globalNumber, 1)
}

run("Screen layouts are remembered per setup: new setups inherit, edits stay local, old setups come back intact") {
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Display", size: CGSize(width: 1512, height: 982))
    let monitor = ConnectedScreen(id: "monitor", name: "Studio Display")

    // A never-seen screen starts on Halves
    var cfg = ShortcutBindings.defaults
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .halves, "no setup entered yet")
    cfg = cfg.enteringSetup(screens: [laptop])
    expectEqual(cfg.setups.count, 1)
    expectEqual(cfg.currentSetup?.displayName, "Built-in Display")
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .halves)

    // Docking for the first time: the laptop keeps what it had, the new monitor starts on Halves
    cfg = cfg.settingScreenLayout(.twoThirdsLeft, forDisplayID: "laptop")
    cfg = cfg.enteringSetup(screens: [laptop, monitor])
    expectEqual(cfg.setups.count, 2)
    expectEqual(cfg.currentSetup?.displayName, "Built-in Display + Studio Display")
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .twoThirdsLeft, "inherits from the setup being left")
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .halves)

    // Changing layouts while docked leaves laptop-only alone
    cfg = cfg.settingScreenLayout(.fullscreen, forDisplayID: "laptop")
    cfg = cfg.settingScreenLayout(.thirds, forDisplayID: "monitor")
    cfg = cfg.enteringSetup(screens: [laptop])
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .twoThirdsLeft, "laptop-only is untouched by docked edits")

    // Monitor only (lid closed) is a third setup and inherits the monitor's last layout
    cfg = cfg.enteringSetup(screens: [monitor])
    expectEqual(cfg.setups.count, 3)
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .thirds)

    // Re-docking restores the docked layouts; arrangement order does not create a new setup
    cfg = cfg.enteringSetup(screens: [monitor, laptop])
    expectEqual(cfg.setups.count, 3, "same screens in a different order is the same setup")
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .fullscreen)
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .thirds)
    expectEqual(cfg.currentSetup?.displayName, "Studio Display + Built-in Display", "names follow current left-to-right order")

    // A setup that is not connected can still be edited by key
    let laptopOnlyKey = ScreenSetup.key(forScreenIDs: ["laptop"])
    cfg = cfg.settingScreenLayout(.quadrants, forDisplayID: "laptop", inSetupWithKey: laptopOnlyKey)
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .fullscreen, "current setup unchanged")
    cfg = cfg.enteringSetup(screens: [laptop])
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .quadrants)

    // Screen sizes are remembered for drawing setups to scale; unknown sizes fall back to 16:10
    expectEqual(cfg.currentSetup?.screens.first?.drawingSize, CGSize(width: 1512, height: 982))
    let monitorOnly = cfg.setups.first { $0.key == ScreenSetup.key(forScreenIDs: ["monitor"]) }
    expectEqual(monitorOnly?.screens.first?.drawingSize, CGSize(width: 1600, height: 1000))

    // Survives a save/load round trip, and settings saved before setups existed still load
    let data = try! JSONEncoder().encode(cfg)
    expectEqual(try! JSONDecoder().decode(ShortcutBindings.self, from: data), cfg)
    let legacy = try! JSONEncoder().encode(ShortcutBindings.defaults)
    var legacyObject = try! JSONSerialization.jsonObject(with: legacy) as! [String: Any]
    legacyObject["setups"] = nil
    legacyObject["activeScreenLayout"] = "thirds"
    let legacyData = try! JSONSerialization.data(withJSONObject: legacyObject)
    let decodedLegacy = try! JSONDecoder().decode(ShortcutBindings.self, from: legacyData)
    expectEqual(decodedLegacy.setups.count, 0)
    expectEqual(decodedLegacy.snapShortcuts, ShortcutBindings.defaults.snapShortcuts)
}

run("Layouts are values: built-ins keep their old ids, old settings load, and a saved layout snaps and numbers like a built-in") {
    // Built-in ids are the names older settings stored, in menu order
    expectEqual(
        ScreenLayout.builtIns.map(\.id),
        ["fullscreen", "halves", "twoThirdsLeft", "twoThirdsRight", "thirds", "quadrants"]
    )
    expectEqual(ScreenLayout.builtIns.map(\.zones.count), [1, 2, 2, 2, 3, 4])
    expectEqual(ScreenLayout.halves.isBuiltIn, true)
    for layout in ScreenLayout.builtIns {
        expectEqual(layout.zones.map(\.index), Array(0..<layout.zones.count), "\(layout.id) zone indexes follow order")
    }

    // Settings saved when a screen's layout was a plain name such as "thirds" still load
    let oldJSON = """
    {"snapShortcuts":[],"throwModifier":"commandOption","currentSetupKey":"laptop",
     "setups":[{"screens":[{"id":"laptop","name":"Built-in Display","layout":"thirds"}]}]}
    """
    let old = try! JSONDecoder().decode(ShortcutBindings.self, from: Data(oldJSON.utf8))
    expectEqual(old.screenLayout(forDisplayID: "laptop"), .thirds)
    expectEqual(old.savedLayouts.count, 0)
    expectEqual(old.allLayouts, ScreenLayout.builtIns)

    // A saved 25/50/25 layout
    let wideCenter = ScreenLayout(id: "custom-1", name: "Wide Center", zones: [
        LayoutZone(id: "zone1", index: 0, displayName: "Zone 1", symbolName: "rectangle", x: 0, y: 0, width: 0.25, height: 1),
        LayoutZone(id: "zone2", index: 1, displayName: "Zone 2", symbolName: "rectangle", x: 0.25, y: 0, width: 0.5, height: 1),
        LayoutZone(id: "zone3", index: 2, displayName: "Zone 3", symbolName: "rectangle", x: 0.75, y: 0, width: 0.25, height: 1),
    ])
    expectEqual(wideCenter.isBuiltIn, false)

    var cfg = ShortcutBindings.defaults
    cfg.savedLayouts = [wideCenter]
    expectEqual(cfg.allLayouts.count, 7)
    expectEqual(cfg.allLayouts.last, wideCenter, "saved layouts come after the built-ins")

    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Display")
    let monitor = ConnectedScreen(id: "monitor", name: "Studio Display")
    cfg = cfg.enteringSetup(screens: [laptop, monitor])
    cfg = cfg.settingScreenLayout(wideCenter, forDisplayID: "monitor")
    expectEqual(cfg.currentSetup?.screens.map(\.layoutID), ["halves", "custom-1"])
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), wideCenter)

    // The saved layout follows the screen into a new setup, like a built-in does
    cfg = cfg.enteringSetup(screens: [monitor])
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), wideCenter)
    cfg = cfg.enteringSetup(screens: [laptop, monitor])

    // Round trip keeps the saved layout and which screen uses it
    let data = try! JSONEncoder().encode(cfg)
    let loaded = try! JSONDecoder().decode(ShortcutBindings.self, from: data)
    expectEqual(loaded, cfg)
    expectEqual(loaded.screenLayout(forDisplayID: "monitor"), wideCenter)

    // Zones are numbered across screens and fill the screen flush
    let laptopDisplay = DisplayInfo(
        id: "laptop", name: "Built-in Display",
        frame: CGRect(x: 0, y: 0, width: 1500, height: 900),
        visibleFrame: CGRect(x: 0, y: 25, width: 1500, height: 875)
    )
    let monitorDisplay = DisplayInfo(
        id: "monitor", name: "Studio Display",
        frame: CGRect(x: 1500, y: 0, width: 2000, height: 1000),
        visibleFrame: CGRect(x: 1500, y: 25, width: 2000, height: 975)
    )
    let zones = WorkspaceZoneMap.build(displays: [monitorDisplay, laptopDisplay]) { cfg.screenLayout(forDisplayID: $0.id) }
    expectEqual(zones.map(\.globalNumber), [1, 2, 3, 4, 5])
    expectEqual(WorkspaceZoneMap.numberRangeLabel(for: "monitor", in: zones), "3–5")
    let visible = monitorDisplay.visibleFrame
    let frames = wideCenter.zones.map { $0.frame(in: visible) }
    expectEqual(frames.map(\.minX), [1500, 2000, 3000])
    expectEqual(frames.map(\.width), [500, 1000, 500])
    expectEqual(frames.map(\.height), [975, 975, 975])

    // Dragging and the prev/next shortcuts work on it as on Thirds
    expectEqual(DragSnapZone.target(for: CGPoint(x: 2500, y: 400), in: visible, layout: wideCenter), .zone(wideCenter.zones[1]))
    expectEqual(
        LayoutNavigation.resolveTarget(for: .rightHalf, currentFrame: frames[1], in: visible, layout: wideCenter),
        .zone(wideCenter.zones[2])
    )
    expectEqual(
        LayoutNavigation.resolveTarget(for: .leftHalf, currentFrame: frames[0], in: visible, layout: wideCenter),
        .zone(wideCenter.zones[2]),
        "wraps around"
    )

    // A layout id that no longer exists falls back to Halves; bad saved layouts are dropped on load
    var missing = cfg
    missing.savedLayouts = []
    expectEqual(missing.screenLayout(forDisplayID: "monitor"), .halves)
    var object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    object["savedLayouts"] = [
        ["id": "halves", "name": "Impostor", "zones": (object["savedLayouts"] as! [[String: Any]])[0]["zones"]!],
        ["id": "custom-empty", "name": "Empty", "zones": [Any]()],
    ]
    let filtered = try! JSONDecoder().decode(ShortcutBindings.self, from: JSONSerialization.data(withJSONObject: object))
    expectEqual(filtered.savedLayouts.count, 0)
    expectEqual(filtered.layout(withID: "halves"), .halves)
}

run("Saved layouts can be added as a copy, renamed and deleted; deleting sends screens back to Halves") {
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Display")
    let monitor = ConnectedScreen(id: "monitor", name: "Studio Display")
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [laptop, monitor])
    cfg = cfg.settingScreenLayout(.thirds, forDisplayID: "monitor")
    expectEqual(cfg.suggestedLayoutName, "Layout 1")

    // A new layout starts as a copy of what the screen is using
    let added = cfg.addingSavedLayout(named: "  Coding  ", copying: cfg.screenLayout(forDisplayID: "monitor"), id: "custom-a")
    cfg = added.bindings.settingScreenLayout(added.layout, forDisplayID: "monitor")
    expectEqual(added.layout.name, "Coding")
    expectEqual(added.layout.zones, ScreenLayout.thirds.zones)
    expectEqual(added.layout.isBuiltIn, false)
    expectEqual(cfg.screenLayout(forDisplayID: "monitor").id, "custom-a")
    expectEqual(cfg.allLayouts.map(\.name).suffix(2), ["Quadrants", "Coding"])

    // An empty name gets the suggestion; ids that clash are refused
    let second = cfg.addingSavedLayout(named: "", copying: .halves, id: "custom-b")
    cfg = second.bindings
    expectEqual(second.layout.name, "Layout 2")
    expectEqual(cfg.suggestedLayoutName, "Layout 3")
    expectEqual(cfg.addingSavedLayout(named: "Clash", copying: .halves, id: "custom-a").bindings, cfg)
    expectEqual(cfg.addingSavedLayout(named: "Clash", copying: .halves, id: "halves").bindings, cfg)
    expectEqual(cfg.addingSavedLayout(named: "Fresh", copying: .halves).layout.id.hasPrefix("custom-"), true)

    // Renaming: saved layouts only, and never to nothing
    cfg = cfg.renamingSavedLayout(withID: "custom-a", to: " Writing ")
    expectEqual(cfg.screenLayout(forDisplayID: "monitor").name, "Writing")
    expectEqual(cfg.renamingSavedLayout(withID: "custom-a", to: "   "), cfg)
    expectEqual(cfg.renamingSavedLayout(withID: "halves", to: "Mine"), cfg)

    // Deleting a layout in use, including in a setup that is not connected
    cfg = cfg.enteringSetup(screens: [monitor])
    expectEqual(cfg.screenLayout(forDisplayID: "monitor").id, "custom-a", "inherited by the monitor-only setup")
    expectEqual(cfg.screenCount(usingLayoutWithID: "custom-a"), 2)
    cfg = cfg.deletingSavedLayout(withID: "custom-a")
    expectEqual(cfg.savedLayouts.map(\.id), ["custom-b"])
    expectEqual(cfg.screenCount(usingLayoutWithID: "custom-a"), 0)
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .halves)
    cfg = cfg.enteringSetup(screens: [laptop, monitor])
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .halves)
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .halves)
    expectEqual(cfg.deletingSavedLayout(withID: "halves"), cfg, "built-ins cannot be deleted")
}

run("Layouts can be hidden from the menus; a screen's current layout is always listed") {
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Display")
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [laptop])
    let added = cfg.addingSavedLayout(named: "Coding", copying: .thirds, id: "custom-a")
    cfg = added.bindings
    expectEqual(cfg.menuLayouts(currentID: "halves").map(\.id), cfg.allLayouts.map(\.id), "nothing hidden at first")

    cfg = cfg.settingLayout(withID: "quadrants", hidden: true)
    cfg = cfg.settingLayout(withID: "twoThirdsRight", hidden: true)
    cfg = cfg.settingLayout(withID: "custom-a", hidden: true)
    expectEqual(cfg.menuLayouts(currentID: "halves").map(\.id), ["fullscreen", "halves", "twoThirdsLeft", "thirds"])
    expectEqual(cfg.allLayouts.count, 7, "hidden layouts still exist")

    // A hidden layout a screen is using stays in that screen's menu and keeps working
    cfg = cfg.settingScreenLayout(.quadrants, forDisplayID: "laptop")
    expectEqual(cfg.screenLayout(forDisplayID: "laptop"), .quadrants)
    expectEqual(cfg.menuLayouts(currentID: "quadrants").map(\.id), ["fullscreen", "halves", "twoThirdsLeft", "thirds", "quadrants"])

    // Showing again, unknown ids, round trip, and deleting a hidden saved layout
    cfg = cfg.settingLayout(withID: "twoThirdsRight", hidden: false)
    expectEqual(cfg.hiddenLayoutIDs, ["quadrants", "custom-a"])
    expectEqual(cfg.settingLayout(withID: "nope", hidden: true), cfg)
    let loaded = try! JSONDecoder().decode(ShortcutBindings.self, from: try! JSONEncoder().encode(cfg))
    expectEqual(loaded, cfg)
    cfg = cfg.deletingSavedLayout(withID: "custom-a")
    expectEqual(cfg.hiddenLayoutIDs, ["quadrants"])

    // Hiding everything leaves only the layout in use
    for layout in cfg.allLayouts {
        cfg = cfg.settingLayout(withID: layout.id, hidden: true)
    }
    expectEqual(cfg.menuLayouts(currentID: "quadrants").map(\.id), ["quadrants"])
}

run("Column editing: 25/50/25 from Halves, zones always tile, reading-order numbers, nine-zone cap") {
    func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.000001 }
    /// Zones fill the unit square exactly: areas add up to 1 and no two zones overlap.
    func tiles(_ zones: [LayoutZone]) -> Bool {
        let rects = zones.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        guard near(rects.reduce(0) { $0 + $1.width * $1.height }, 1) else { return false }
        for (i, a) in rects.enumerated() {
            guard a.minX > -0.000001, a.minY > -0.000001, a.maxX < 1.000001, a.maxY < 1.000001 else { return false }
            for b in rects[(i + 1)...] {
                let overlap = a.intersection(b)
                if !overlap.isNull, overlap.width > 0.000001, overlap.height > 0.000001 { return false }
            }
        }
        return true
    }

    // Every built-in reads as columns and comes back with the same geometry in the same order
    for layout in ScreenLayout.builtIns {
        guard let columns = ColumnLayout(zones: layout.zones) else {
            expectEqual(layout.id, "", "built-in is not columns")
            continue
        }
        let rebuilt = columns.zones
        expectEqual(rebuilt.count, layout.zones.count, layout.id)
        for (a, b) in zip(rebuilt, layout.zones) {
            expectEqual(near(a.x, b.x) && near(a.y, b.y) && near(a.width, b.width) && near(a.height, b.height), true, "\(layout.id) zone \(b.index)")
        }
        expectEqual(rebuilt.map(\.index), Array(0..<rebuilt.count))
    }
    expectEqual(ColumnLayout(zones: ScreenLayout.quadrants.zones)?.columns.map(\.split), [0.5, 0.5])

    // Zones that are not columns are refused
    let overlapping = [
        LayoutZone(id: "a", index: 0, displayName: "", symbolName: "", x: 0, y: 0, width: 0.6, height: 1),
        LayoutZone(id: "b", index: 1, displayName: "", symbolName: "", x: 0.5, y: 0, width: 0.5, height: 1),
    ]
    expectEqual(ColumnLayout(zones: overlapping) == nil, true)
    expectEqual(ColumnLayout(zones: Array(ScreenLayout.thirds.zones.prefix(2))) == nil, true, "a gap on the right")
    expectEqual(ColumnLayout(zones: []) == nil, true)

    // 25/50/25 starting from Halves: cut the left column in two, then drag the second line
    var layout = ColumnLayout(zones: ScreenLayout.halves.zones)!
    expectEqual(layout.divideColumn(0), true)
    expectEqual(layout.columns.map(\.width), [0.25, 0.25, 0.5])
    layout.moveDivider(1, to: 0.752)
    expectEqual(layout.columns.map(\.width), [0.25, 0.5, 0.25], "snaps to whole percents")
    expectEqual(layout.zones.map(\.x), [0, 0.25, 0.75])
    expectEqual(layout.zones.map(\.displayName), ["Column 1", "Column 2", "Column 3"])
    expectEqual(tiles(layout.zones), true)
    let frames = layout.zones.map { $0.frame(in: CGRect(x: 0, y: 25, width: 1512, height: 957)) }
    expectEqual(frames.map(\.minX), [0, 378, 1134])
    expectEqual(frames.map(\.maxX), [378, 1134, 1512], "flush, no gaps")

    // Lines stop a tenth short of their neighbours and snap to exact thirds
    layout.moveDivider(0, to: -1)
    expectEqual(near(layout.columns[0].width, 0.1), true)
    layout.moveDivider(0, to: 5)
    expectEqual(near(layout.columns[0].width, 0.65) && near(layout.columns[1].width, 0.1), true)
    layout.moveDivider(0, to: 0.335)
    expectEqual(layout.edges[1], CGFloat(1) / 3)
    expectEqual(tiles(layout.zones), true)
    let before = layout
    layout.moveDivider(2, to: 0.5)
    layout.moveDivider(-1, to: 0.5)
    expectEqual(layout, before, "no such line")

    // Splitting a column: numbers run across the top row, then the bottom zones
    layout = ColumnLayout(zones: ScreenLayout.thirds.zones)!
    expectEqual(layout.toggleSplit(inColumn: 1), true)
    layout.moveSplit(inColumn: 1, to: 0.7)
    expectEqual(layout.zoneCount, 4)
    expectEqual(layout.zones.map(\.displayName), ["Column 1", "Column 2 Top", "Column 3", "Column 2 Bottom"])
    expectEqual(layout.zones.map(\.height), [1, 0.7, 1, CGFloat(1) - 0.7])
    expectEqual(tiles(layout.zones), true)
    layout.moveSplit(inColumn: 1, to: 0.99)
    expectEqual(layout.columns[1].split, 0.9)
    layout.moveSplit(inColumn: 0, to: 0.3)
    expectEqual(layout.columns[0].split, nil, "an unsplit column has no line to move")
    expectEqual(ColumnLayout(zones: layout.zones), layout, "survives being saved as zones")
    expectEqual(layout.columnIndex(atX: 0.1), 0)
    expectEqual(layout.columnIndex(atX: 0.5), 1)
    expectEqual(layout.columnIndex(atX: 0.999), 2)

    // Removing a column hands its width to the left neighbour (the first hands it right)
    expectEqual(layout.removeColumn(1), true)
    expectEqual(layout.columns.count, 2)
    expectEqual(near(layout.columns[0].width, 2.0 / 3.0), true)
    expectEqual(layout.removeColumn(0), true)
    expectEqual(layout.columns.map(\.width), [1])
    expectEqual(layout.zones.map(\.displayName), ["Whole Screen"])
    expectEqual(layout.removeColumn(0), false, "the last column stays")
    expectEqual(layout.toggleSplit(inColumn: 0), true)
    expectEqual(layout.toggleSplit(inColumn: 0), true)
    expectEqual(layout.zoneCount, 1)

    // Never more than nine zones, never a column under a tenth
    layout = ColumnLayout(zones: ScreenLayout.quadrants.zones)!
    while layout.divideColumn(layout.widestColumnIndex) {}
    expectEqual(layout.zoneCount, 9)
    expectEqual(layout.canToggleSplit(inColumn: 3), false, "splitting would make ten")
    expectEqual(layout.canToggleSplit(inColumn: 0), true, "joining a split column is still allowed")
    expectEqual(tiles(layout.zones), true)
    expectEqual(layout.zones.map(\.index), Array(0..<9))
    layout = ColumnLayout(zones: ScreenLayout.fullscreen.zones)!
    while layout.divideColumn(0) {}
    expectEqual(layout.columns.map(\.width), [0.125, 0.125, 0.25, 0.5], "an eighth is too narrow to cut again")

    // Saving edited zones: saved layouts only, and every screen on the layout follows
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Display")
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [laptop])
    let added = cfg.addingSavedLayout(named: "Wide Center", copying: .halves, id: "custom-a")
    cfg = added.bindings.settingScreenLayout(added.layout, forDisplayID: "laptop")
    var wide = ColumnLayout(zones: added.layout.zones)!
    wide.divideColumn(0)
    wide.moveDivider(1, to: 0.75)
    cfg = cfg.settingZones(wide.zones, forSavedLayoutWithID: "custom-a")
    expectEqual(cfg.screenLayout(forDisplayID: "laptop").zones.map(\.width), [0.25, 0.5, 0.25])
    expectEqual(cfg.settingZones(wide.zones, forSavedLayoutWithID: "halves"), cfg)
    expectEqual(cfg.settingZones([], forSavedLayoutWithID: "custom-a"), cfg)
    expectEqual(ScreenLayout.halves.zones.count, 2, "the built-in it was copied from is untouched")
}

run("Screen nicknames replace system names everywhere, follow the screen across setups, and can be cleared") {
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Retina Display")
    let monitor = ConnectedScreen(id: "monitor", name: "LS32FG51x")
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [monitor])
    cfg = cfg.enteringSetup(screens: [laptop, monitor])
    expectEqual(cfg.displayName(for: cfg.currentSetup!), "Built-in Retina Display + LS32FG51x")

    cfg = cfg.settingNickname("  Monitor ", forScreenID: "monitor", systemName: "LS32FG51x")
    cfg = cfg.settingNickname("Laptop", forScreenID: "laptop", systemName: "Built-in Retina Display")
    expectEqual(cfg.screenName(forID: "monitor", systemName: "LS32FG51x"), "Monitor", "trimmed")
    expectEqual(cfg.displayName(for: cfg.currentSetup!), "Laptop + Monitor")
    expectEqual(cfg.displayName(for: cfg.setups[0]), "Monitor", "the nickname follows the screen into other setups")
    expectEqual(cfg.currentSetup?.screens.last?.name, "LS32FG51x", "the system name is kept underneath")

    // Clearing the name, or typing the system name, goes back to the system name
    cfg = cfg.settingNickname("", forScreenID: "monitor", systemName: "LS32FG51x")
    expectEqual(cfg.screenName(forID: "monitor", systemName: "LS32FG51x"), "LS32FG51x")
    cfg = cfg.settingNickname("Built-in Retina Display", forScreenID: "laptop", systemName: "Built-in Retina Display")
    expectEqual(cfg.screenNicknames.count, 0)

    // Nicknames survive a save/load round trip and reconnecting
    cfg = cfg.settingNickname("Monitor", forScreenID: "monitor", systemName: "LS32FG51x")
    let data = try! JSONEncoder().encode(cfg)
    let loaded = try! JSONDecoder().decode(ShortcutBindings.self, from: data)
    expectEqual(loaded.enteringSetup(screens: [monitor]).displayName(for: loaded.setups[0]), "Monitor")
}

run("Setups can be named and forgotten; the connected setup stays, and orphaned nicknames go with a forgotten setup") {
    let laptop = ConnectedScreen(id: "laptop", name: "Built-in Retina Display")
    let monitor = ConnectedScreen(id: "monitor", name: "LS32FG51x")
    let projector = ConnectedScreen(id: "projector", name: "EPSON PJ")
    var cfg = ShortcutBindings.defaults.enteringSetup(screens: [laptop, projector])
    cfg = cfg.settingNickname("Projector", forScreenID: "projector", systemName: "EPSON PJ")
    cfg = cfg.settingNickname("Laptop", forScreenID: "laptop", systemName: "Built-in Retina Display")
    cfg = cfg.enteringSetup(screens: [laptop, monitor])
    let deskKey = ScreenSetup.key(forScreenIDs: ["laptop", "monitor"])
    let talkKey = ScreenSetup.key(forScreenIDs: ["laptop", "projector"])

    // Naming
    cfg = cfg.settingSetupName(" Desk ", forSetupWithKey: deskKey)
    expectEqual(cfg.displayName(for: cfg.currentSetup!), "Desk")
    expectEqual(cfg.automaticName(for: cfg.currentSetup!), "Laptop + LS32FG51x")
    expectEqual(cfg.currentSetupKey, deskKey, "naming a setup does not change which setup it is")
    cfg = cfg.settingScreenLayout(.thirds, forDisplayID: "monitor")
    cfg = cfg.enteringSetup(screens: [monitor, laptop])
    expectEqual(cfg.displayName(for: cfg.currentSetup!), "Desk", "the name survives reconnecting")
    expectEqual(cfg.screenLayout(forDisplayID: "monitor"), .thirds)

    // Clearing, or typing the automatic name, goes back to automatic
    cfg = cfg.settingSetupName("", forSetupWithKey: deskKey)
    expectEqual(cfg.currentSetup?.customName, nil)
    cfg = cfg.settingSetupName("LS32FG51x + Laptop", forSetupWithKey: deskKey)
    expectEqual(cfg.currentSetup?.customName, nil)

    // Forgetting
    let beforeForget = cfg
    cfg = cfg.forgettingSetup(withKey: deskKey)
    expectEqual(cfg, beforeForget, "the connected setup cannot be forgotten")
    cfg = cfg.forgettingSetup(withKey: talkKey)
    expectEqual(cfg.setups.map(\.key), [deskKey])
    expectEqual(cfg.screenNicknames["projector"], nil, "nickname of a screen in no setup is dropped")
    expectEqual(cfg.screenNicknames["laptop"], "Laptop", "nickname of a screen still in use is kept")
    expectEqual(cfg.forgettingSetup(withKey: "nope"), cfg, "unknown key is a no-op")

    // A forgotten setup starts fresh if its screens come back
    cfg = cfg.enteringSetup(screens: [laptop, projector])
    expectEqual(cfg.screenName(forID: "projector", systemName: "EPSON PJ"), "EPSON PJ")

    // Custom names survive a save/load round trip
    cfg = cfg.settingSetupName("Talks", forSetupWithKey: talkKey)
    let data = try! JSONEncoder().encode(cfg)
    expectEqual(try! JSONDecoder().decode(ShortcutBindings.self, from: data), cfg)
}

print("Summary: \(passedCount) assertions passed, \(failedCount) failed.")
if failedCount > 0 {
    exit(1)
}
