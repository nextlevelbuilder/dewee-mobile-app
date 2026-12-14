// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DeweeAuth",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DeweeAuth", targets: ["DeweeAuth"]),
    ],
    dependencies: [
        .package(path: "../DeweeCore"),
        .package(path: "../DeweeNetworking"),
    ],
    targets: [
        .target(
            name: "DeweeAuth",
            dependencies: [
                .product(name: "DeweeCore", package: "DeweeCore"),
                .product(name: "DeweeNetworking", package: "DeweeNetworking"),
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "DeweeAuthTests",
            dependencies: [
                "DeweeAuth",
                .product(name: "DeweeTestSupport", package: "DeweeCore"),
            ]
        ),
    ]
)
