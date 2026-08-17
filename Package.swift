// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "RepoWatch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RepoWatch", targets: ["RepoWatchApp"])
    ],
    targets: [
        .executableTarget(
            name: "RepoWatchApp",
            path: "Sources/RepoWatchApp"
        ),
        .testTarget(
            name: "RepoWatchTests",
            dependencies: ["RepoWatchApp"],
            path: "Tests/RepoWatchTests"
        )
    ]
)
