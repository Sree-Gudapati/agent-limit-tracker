// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Gauge",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GaugeCore", targets: ["GaugeCore"]),
        .executable(name: "GaugeApp", targets: ["GaugeApp"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "GaugeCore"
        ),
        .executableTarget(
            name: "GaugeApp",
            dependencies: ["GaugeCore"]
        ),
        .testTarget(
            name: "GaugeCoreTests",
            dependencies: ["GaugeCore"]
        ),
    ]
)
