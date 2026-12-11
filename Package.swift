// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EdgeDashboard",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "EdgeCore"),
        .target(name: "EdgeServices", dependencies: ["EdgeCore"]),
        .target(name: "EdgeWidgets", dependencies: ["EdgeCore"]),
        .executableTarget(name: "EdgeShell", dependencies: ["EdgeCore", "EdgeServices", "EdgeWidgets"]),
        .executableTarget(name: "edgectl", dependencies: ["EdgeCore"]),
        .testTarget(name: "EdgeCoreTests", dependencies: ["EdgeCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "EdgeServicesTests", dependencies: ["EdgeServices", "EdgeCore"]),
        .testTarget(name: "EdgeWidgetsTests", dependencies: ["EdgeWidgets", "EdgeCore"], exclude: ["Fixtures"]),
    ]
)
