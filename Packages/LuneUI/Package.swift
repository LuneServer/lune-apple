// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "LuneUI",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
    ],
    products: [
        .library(
            name: "LuneUI",
            targets: ["LuneUI"]
        ),
    ],
    targets: [
        .target(
            name: "LuneUI",
            path: "Sources/LuneUI"
        ),
    ]
)
