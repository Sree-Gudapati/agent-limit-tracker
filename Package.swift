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
            dependencies: ["GaugeCore"],
            resources: [
                .copy("OpenAIBlossom.png"), .copy("ClaudeCode.png"),
                .copy("Antigravity.png"), .copy("LobeIcons-LICENSE.txt"),
                .copy("robot-excited.svg"), .copy("MaterialDesign-LICENSE.txt"),
                .copy("OpenCode.png"), .copy("Cursor.png"), .copy("Copilot.png"), .copy("Gemini.png"),
                .copy("Aider.png"), .copy("Goose.png"), .copy("Amp.png"), .copy("Qwen.png"),
                .copy("Muse.png"), .copy("Grok.png"), .copy("Crush.png"), .copy("Pi.png"),
                .copy("Hermes.png"), .copy("OpenClaw.png"), .copy("OpenHands.png"), .copy("Cline.png"),
                .copy("Kilo.png"), .copy("Kimi.png"), .copy("Kiro.png"), .copy("Vibe.png"),
                .copy("DeepSeek.png"), .copy("Factory.png"), .copy("OMP.png"),
            ]
        ),
        .testTarget(
            name: "GaugeCoreTests",
            dependencies: ["GaugeCore"]
        ),
    ]
)
