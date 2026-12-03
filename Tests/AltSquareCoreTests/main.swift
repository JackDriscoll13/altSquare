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

run("Halves tile flush with zero gap or overlap on negative-Y 27-inch display") {
    let visible = monitor27.visibleFrame
    let current = CGRect(x: 1600, y: -300, width: 800, height: 600)

    let left = SnapGeometry.targetFrame(for: .leftHalf, in: visible, currentWindowFrame: current)!
    let right = SnapGeometry.targetFrame(for: .rightHalf, in: visible, currentWindowFrame: current)!
    let top = SnapGeometry.targetFrame(for: .topHalf, in: visible, currentWindowFrame: current)!
    let bottom = SnapGeometry.targetFrame(for: .bottomHalf, in: visible, currentWindowFrame: current)!

    expectEqual(left.minX, visible.minX)
    expectEqual(left.maxX, right.minX)
    expectEqual(right.maxX, visible.maxX)
    expectEqual(left.width + right.width, visible.width)
    expectEqual(left.minY, -433)
    expectEqual(left.height, visible.height)

    expectEqual(top.minY, visible.minY)
    expectEqual(top.maxY, bottom.minY)
    expectEqual(bottom.maxY, visible.maxY)
    expectEqual(top.height + bottom.height, visible.height)
}

run("Thirds and two-thirds tile flush even on widths not divisible by 3") {
    // 2560 % 3 == 1 — ensures zero 1px gap or overlap
    let visible = monitor27.visibleFrame
    let current = CGRect(x: 1600, y: -300, width: 800, height: 600)

    let first = SnapGeometry.targetFrame(for: .firstThird, in: visible, currentWindowFrame: current)!
    let center = SnapGeometry.targetFrame(for: .centerThird, in: visible, currentWindowFrame: current)!
    let last = SnapGeometry.targetFrame(for: .lastThird, in: visible, currentWindowFrame: current)!
    let firstTwo = SnapGeometry.targetFrame(for: .firstTwoThirds, in: visible, currentWindowFrame: current)!
    let lastTwo = SnapGeometry.targetFrame(for: .lastTwoThirds, in: visible, currentWindowFrame: current)!

    expectEqual(first.minX, visible.minX)
    expectEqual(first.maxX, center.minX)
    expectEqual(center.maxX, last.minX)
    expectEqual(last.maxX, visible.maxX)
    expectEqual(first.width + center.width + last.width, visible.width)

    expectEqual(firstTwo.minX, visible.minX)
    expectEqual(firstTwo.maxX, last.minX)
    expectEqual(lastTwo.minX, center.minX)
    expectEqual(lastTwo.maxX, visible.maxX)
}

run("Center preserves window size when smaller and clamps when larger") {
    let small = CGRect(x: 0, y: 0, width: 800, height: 600)
    let centeredSmall = SnapGeometry.targetFrame(for: .center, in: laptopDisplay.visibleFrame, currentWindowFrame: small)!
    expectEqual(centeredSmall.size, CGSize(width: 800, height: 600))
    expectEqual(centeredSmall.minX, 356)
    expectEqual(centeredSmall.minY, 37 + floor((945 - 600) / 2))

    let oversized = CGRect(x: 1512, y: -433, width: 2560, height: 1415)
    let centeredClamped = SnapGeometry.targetFrame(for: .center, in: laptopDisplay.visibleFrame, currentWindowFrame: oversized)!
    expectEqual(centeredClamped, laptopDisplay.visibleFrame)
}

run("Moving window between displays scales proportionally and clamps inside target visible bounds") {
    let leftHalf27 = SnapGeometry.targetFrame(for: .leftHalf, in: monitor27.visibleFrame, currentWindowFrame: .zero)!
    let moved = SnapGeometry.moveFrame(leftHalf27, from: monitor27, to: laptopDisplay)
    expectEqual(moved, CGRect(x: 0, y: 37, width: 756, height: 945))
}

run("Adjacent display cycles deterministically in left-to-right order") {
    let displays = [monitor27, laptopDisplay]
    expectEqual(SnapGeometry.adjacentDisplay(from: laptopDisplay, in: displays, direction: 1), monitor27)
    expectEqual(SnapGeometry.adjacentDisplay(from: monitor27, in: displays, direction: 1), laptopDisplay)
    expectEqual(SnapGeometry.adjacentDisplay(from: monitor27, in: displays, direction: -1), laptopDisplay)
}

print("Summary: \(passedCount) assertions passed, \(failedCount) failed.")
if failedCount > 0 {
    exit(1)
}
