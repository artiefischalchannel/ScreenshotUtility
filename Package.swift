// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SnipGoat",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SnipGoat", targets: ["ScreenshotUtility"])
    ],
    targets: [
        .executableTarget(name: "ScreenshotUtility"),
        .testTarget(name: "ScreenshotUtilityTests", dependencies: ["ScreenshotUtility"])
    ]
)
