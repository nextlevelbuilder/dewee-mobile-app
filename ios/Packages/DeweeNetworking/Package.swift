// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DeweeNetworking",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DeweeNetworking", targets: ["DeweeNetworking"]),
    ],
    dependencies: [
        .package(path: "../DeweeCore"),
    ],
    targets: [
        .target(
            name: "DeweeNetworking",
            dependencies: [.product(name: "DeweeCore", package: "DeweeCore")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "DeweeNetworkingTests",
            dependencies: [
                "DeweeNetworking",
                .product(name: "DeweeTestSupport", package: "DeweeCore"),
            ]
        ),
    ]
)
