// swift-tools-version: 6.4
// Builds the model of the app for the tests: swift test.
// build.sh builds the app itself.
import PackageDescription

// The same settings as in build.sh: Swift 6, the main actor by default, and the approachable concurrency of Swift 6.2.
let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Kuvalajittelija",
    platforms: [.macOS(.v27)],
    targets: [
        .target(name: "Core", path: "Sources/Core", swiftSettings: settings),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests", swiftSettings: settings),
    ]
)
