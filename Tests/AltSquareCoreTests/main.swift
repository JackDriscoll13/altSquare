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

print("Summary: \(passedCount) assertions passed, \(failedCount) failed.")
if failedCount > 0 {
    exit(1)
}
