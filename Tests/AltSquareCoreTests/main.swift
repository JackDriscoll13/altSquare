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
    expectEqual(bindings.switcherLayout, .verticalWithPreview)
    bindings.switcherLayout = .horizontalThumbnails
    let data = try! JSONEncoder().encode(bindings)
    let decoded = try! JSONDecoder().decode(ShortcutBindings.self, from: data)
    expectEqual(decoded.switcherLayout, .horizontalThumbnails)

    // Backward-compatible decoding when switcherLayout key is absent
    let legacyJSON = #"{"snapShortcuts":[],"throwModifier":"commandOption"}"#.data(using: .utf8)!
    let legacyDecoded = try! JSONDecoder().decode(ShortcutBindings.self, from: legacyJSON)
    expectEqual(legacyDecoded.switcherLayout, .verticalWithPreview, "defaults when absent")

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

print("Summary: \(passedCount) assertions passed, \(failedCount) failed.")
if failedCount > 0 {
    exit(1)
}
