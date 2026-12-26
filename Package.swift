// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ZonePilot",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ZonePilot", targets: ["ZonePilot"])
    ],
    targets: [
        .executableTarget(
            name: "ZonePilot",
            path: "Sources/ZonePilot",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
