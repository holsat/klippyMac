// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KlippyCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "KlippyCore",
            targets: ["KlippyCore"]
        )
    ],
    targets: [
        .target(
            name: "KlippyCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KlippyCoreTests",
            dependencies: ["KlippyCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
