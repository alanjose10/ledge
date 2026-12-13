// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ledge",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "LedgeCore"),
        .target(name: "LedgeServices", dependencies: ["LedgeCore"]),
        .target(name: "LedgeWidgets", dependencies: ["LedgeCore"]),
        .executableTarget(name: "LedgeShell", dependencies: ["LedgeCore", "LedgeServices", "LedgeWidgets"]),
        .executableTarget(name: "ledgectl", dependencies: ["LedgeCore"]),
        .testTarget(name: "LedgeCoreTests", dependencies: ["LedgeCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "LedgeServicesTests", dependencies: ["LedgeServices", "LedgeCore"]),
        .testTarget(name: "LedgeWidgetsTests", dependencies: ["LedgeWidgets", "LedgeCore"], exclude: ["Fixtures"]),
    ]
)
