// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeweeFeatures",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DeweeFeatures", targets: ["DeweeFeatures"]),
    ],
    dependencies: [
        .package(path: "../DeweeCore"),
        .package(path: "../DeweeNetworking"),
    ],
    targets: [
        .target(
            name: "DeweeFeatures",
            dependencies: [
                .product(name: "DeweeCore", package: "DeweeCore"),
                .product(name: "DeweeNetworking", package: "DeweeNetworking"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DeweeFeaturesTests",
            dependencies: [
                "DeweeFeatures",
                .product(name: "DeweeTestSupport", package: "DeweeCore"),
            ],
            // Test doubles and XCTest stay in Swift 5 mode; shipped code is Swift 6.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
