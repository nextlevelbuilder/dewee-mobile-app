// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DeweeCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DeweeCore", targets: ["DeweeCore"]),
        // Loads the shared synthetic fixtures in tests/conformance for every package's tests.
        .library(name: "DeweeTestSupport", targets: ["DeweeTestSupport"]),
    ],
    targets: [
        .target(name: "DeweeCore", swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "DeweeTestSupport", path: "Sources/DeweeTestSupport"),
        .testTarget(name: "DeweeCoreTests", dependencies: ["DeweeCore", "DeweeTestSupport"]),
    ]
)
