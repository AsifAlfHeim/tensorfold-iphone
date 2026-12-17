// swift-tools-version:5.9
// The app compiles these same sources under project.yml, so `swift test` exercises the cores that ship.
import PackageDescription

// Model downloads use CryptoKit and the paired session uses Combine. Box checks build the portable cores.
#if os(Linux)
let appleProducts: [Product] = []
let appleTargets: [Target] = []
#else
let appleProducts: [Product] = [
    .library(name: "ModelDownloadCore", targets: ["ModelDownloadCore"]),
    .library(name: "DuoLinkCore", targets: ["DuoLinkCore"]),
    .executable(name: "tfdl", targets: ["tfdl"]),
]
let appleTargets: [Target] = [
    .target(name: "ModelDownloadCore", path: "Sources/Models/Core"),
    .target(name: "DuoLinkCore", path: "Sources/DuoLink/Core", exclude: ["Scene"]),
    .testTarget(name: "DuoLinkCoreTests", dependencies: ["DuoLinkCore"], path: "Tests/DuoLinkCoreTests"),
    .executableTarget(name: "tfdl", dependencies: ["ModelDownloadCore"], path: "Tools/tfdl"),
    .testTarget(name: "ModelDownloadCoreTests", dependencies: ["ModelDownloadCore", "tfdl"], path: "Tests/ModelDownloadCoreTests"),
]
#endif

let package = Package(
    name: "ModelDownloadCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "LayoutCore", targets: ["LayoutCore"]),
        .library(name: "VoiceCore", targets: ["VoiceCore"]),
        .library(name: "MemoryCore", targets: ["MemoryCore"]),
        .library(name: "SceneCore", targets: ["SceneCore"]),
    ] + appleProducts,
    targets: [
        .target(name: "LayoutCore", path: "Sources/Layout"),
        .target(name: "VoiceCore", path: "Sources/Voice/Core"),
        .target(name: "MemoryCore", path: "Sources/Memory"),
        .target(name: "SceneCore", path: "Sources/DuoLink/Core/Scene"),
        .testTarget(name: "SceneCoreTests", dependencies: ["SceneCore"]),
        .testTarget(name: "LayoutCoreTests", dependencies: ["LayoutCore"], path: "Tests/LayoutCoreTests"),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"], path: "Tests/VoiceCoreTests"),
        .testTarget(name: "MemoryCoreTests", dependencies: ["MemoryCore"], path: "Tests/MemoryCoreTests"),
    ] + appleTargets,
    swiftLanguageVersions: [.v5]
)
