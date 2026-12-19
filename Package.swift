// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GGScheduler",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "GGSchedulerCore", targets: ["GGSchedulerCore"]),
        .executable(name: "GGScheduler", targets: ["GGScheduler"])
    ],
    targets: [
        .target(
            name: "GGSchedulerCore",
            path: "Sources/GGSchedulerCore"
        ),
        .executableTarget(
            name: "GGScheduler",
            dependencies: ["GGSchedulerCore"],
            path: "Sources/GGScheduler"
        ),
        .testTarget(
            name: "GGSchedulerTests",
            dependencies: ["GGSchedulerCore"],
            path: "Tests/GGSchedulerTests"
        )
    ]
)
