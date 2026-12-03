// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AltSquare",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "AltSquare", targets: ["AltSquare"])
    ],
    targets: [
        .target(
            name: "AltSquareCore",
            path: "Sources/AltSquareCore"
        ),
        .executableTarget(
            name: "AltSquare",
            dependencies: ["AltSquareCore"],
            path: "Sources/AltSquare"
        ),
        // Executable test harness so tests run with just macOS Command Line Tools (no Xcode XCTest required).
        .executableTarget(
            name: "AltSquareCoreTests",
            dependencies: ["AltSquareCore"],
            path: "Tests/AltSquareCoreTests"
        )
    ]
)
