// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IslandActivityKit",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "IslandActivityKit",
            targets: ["IslandActivityKit"]
        ),
    ],
    targets: [
        .target(
            name: "IslandActivityKit",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5, .v6]
)
