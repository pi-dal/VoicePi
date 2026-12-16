// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoicePiCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "VoicePiCore",
            targets: ["VoicePiCore"]
        ),
    ],
    targets: [
        .target(
            name: "VoicePiCore",
            dependencies: [],
            path: "Sources/VoicePiCore"
        ),
        .testTarget(
            name: "VoicePiCoreTests",
            dependencies: ["VoicePiCore"],
            path: "Tests/VoicePiCoreTests"
        ),
    ]
)