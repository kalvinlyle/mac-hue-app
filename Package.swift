// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lumen",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LumenCore", targets: ["LumenCore"]),
        .executable(name: "Lumen", targets: ["Lumen"]),
        .executable(name: "lumen-cli", targets: ["LumenCLI"])
    ],
    targets: [
        .target(
            name: "LumenCore",
            path: "Sources/LumenCore"
        ),
        .executableTarget(
            name: "Lumen",
            dependencies: ["LumenCore"],
            path: "Sources/LumenApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "LumenCLI",
            dependencies: ["LumenCore"],
            path: "Sources/LumenCLI"
        ),
        .testTarget(
            name: "LumenCoreTests",
            dependencies: ["LumenCore"],
            path: "Tests/LumenCoreTests"
        )
    ]
)
