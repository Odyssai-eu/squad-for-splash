// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SquadForSplash",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "SquadKit",
            path: "Sources/SquadKit"
        ),
        .target(
            name: "SquadUI",
            dependencies: ["SquadKit"],
            path: "Sources/SquadUI"
        ),
        .executableTarget(
            name: "SquadForSplash",
            dependencies: ["SquadKit", "SquadUI"],
            path: "Sources/SquadForSplash"
        ),
        .testTarget(
            name: "SquadKitTests",
            dependencies: ["SquadKit"],
            path: "Tests/SquadKitTests"
        ),
    ]
)
