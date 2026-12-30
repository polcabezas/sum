// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SumCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "SumCore",
            targets: ["SumCore"]
        )
    ],
    targets: [
        .target(
            name: "SumCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "SumCoreTests",
            dependencies: ["SumCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
