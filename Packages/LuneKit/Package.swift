// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LuneKit",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "LuneKit",
            targets: ["LuneKit"]
        )
    ],
    targets: [
        .target(
            name: "LuneKit",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "LuneKitTests",
            dependencies: ["LuneKit"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
