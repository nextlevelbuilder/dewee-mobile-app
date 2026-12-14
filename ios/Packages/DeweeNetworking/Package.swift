// swift-tools-version: 6.0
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
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DeweeNetworkingTests",
            dependencies: [
                "DeweeNetworking",
                .product(name: "DeweeTestSupport", package: "DeweeCore"),
            ],
            // Test doubles and XCTest stay in Swift 5 mode; shipped code is Swift 6.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
