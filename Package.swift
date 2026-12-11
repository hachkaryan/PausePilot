// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PausePilot",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PausePilot", targets: ["PausePilot"])
    ],
    targets: [
        .executableTarget(
            name: "PausePilot",
            path: "Sources/PausePilot"
        ),
        .testTarget(
            name: "PausePilotTests",
            dependencies: ["PausePilot"],
            path: "Tests/PausePilotTests"
        )
    ]
)
