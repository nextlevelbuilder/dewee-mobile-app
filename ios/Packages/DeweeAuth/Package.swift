// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeweeAuth",
    platforms: [.iOS("17.4"), .macOS(.v14)],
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
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DeweeAuthTests",
            dependencies: [
                "DeweeAuth",
                .product(name: "DeweeTestSupport", package: "DeweeCore"),
            ],
            // Test doubles and XCTest stay in Swift 5 mode; shipped code is Swift 6.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
