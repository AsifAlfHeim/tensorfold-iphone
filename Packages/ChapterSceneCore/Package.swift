// swift-tools-version:5.9
// Chapter-to-Scene core: import, segmentation, prompts, render queue, cache and reader layout math.
// The app compiles these same sources under project.yml, so `swift test` exercises the code that ships.
import PackageDescription

let package = Package(
    name: "ChapterSceneCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "ChapterSceneCore", targets: ["ChapterSceneCore"])],
    targets: [
        .target(name: "ChapterSceneCore"),
        .testTarget(name: "ChapterSceneCoreTests", dependencies: ["ChapterSceneCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
