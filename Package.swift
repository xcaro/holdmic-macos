// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HoldMic",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HoldMic", targets: ["HoldMic"]),
        .executable(name: "HoldMicWatchdog", targets: ["HoldMicWatchdog"]),
        .executable(name: "mic-inspect", targets: ["MicInspect"]),
    ],
    targets: [
        .target(name: "HoldMicCore"),
        .target(name: "HoldMicAudio", dependencies: ["HoldMicCore"]),
        .target(name: "HoldMicMac", dependencies: ["HoldMicCore", "HoldMicAudio"]),
        .executableTarget(name: "HoldMic", dependencies: ["HoldMicMac", "HoldMicCore", "HoldMicAudio"]),
        .executableTarget(name: "HoldMicWatchdog", dependencies: ["HoldMicCore", "HoldMicAudio"]),
        .executableTarget(name: "MicInspect", dependencies: ["HoldMicAudio"]),
        .testTarget(name: "HoldMicTests", dependencies: ["HoldMicCore", "HoldMicAudio", "HoldMicMac", "HoldMic"]),
    ]
)
