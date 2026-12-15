// swift-tools-version: 6.0
// Builds the model of the app for the tests: swift test.
// build.sh builds the app itself.
import PackageDescription

let package = Package(
    name: "Kuvalajittelija",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "Core", path: "Sources/Core", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
