// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FoxMacMenuBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "FoxMacMenuBar", targets: ["FoxMacMenuBar"])
    ],
    targets: [
        .executableTarget(
            name: "FoxMacMenuBar",
            path: "Sources/FoxMacMenuBar"
        ),
        .testTarget(
            name: "FoxMacMenuBarTests",
            dependencies: ["FoxMacMenuBar"],
            path: "Tests/FoxMacMenuBarTests"
        )
    ]
)
