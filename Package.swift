// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoidCat",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "VoidCatCore",
            targets: ["VoidCatCore"]
        ),
        .executable(
            name: "VoidCat",
            targets: ["VoidCat"]
        )
    ],
    targets: [
        .target(
            name: "VoidCatCore",
            path: "Sources/VoidCatCore"
        ),
        .executableTarget(
            name: "VoidCat",
            dependencies: ["VoidCatCore"],
            path: "Sources/VoidCat"
        ),
        .testTarget(
            name: "VoidCatTests",
            dependencies: ["VoidCatCore"],
            path: "Tests/VoidCatTests"
        )
    ]
)
