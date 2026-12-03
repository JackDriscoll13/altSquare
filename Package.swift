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
        .executableTarget(
            name: "AltSquare",
            path: "Sources/AltSquare"
        )
    ]
)
