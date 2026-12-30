// swift-tools-version:5.9
// MissionControl is the platform-neutral core of Alena: models, the HTTPS client, failover resolution, Duo layout
// posture and Event Packet export. The app compiles the same files as part of its own target (project.yml takes
// everything under Sources), so `swift test` on a Mac exercises the code that ships. SwiftUI lives in Sources/UI.
// AlenaTheme builds only the theme tokens from there, so a Mac can test that a theme change reaches the views.
import PackageDescription

let package = Package(
    name: "Alena",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MissionControl", targets: ["MissionControl"]),
    ],
    targets: [
        .target(name: "MissionControl", path: "Sources/MissionControl"),
        .testTarget(name: "MissionControlTests", dependencies: ["MissionControl"], path: "Tests/MissionControlTests"),
    ],
    swiftLanguageVersions: [.v5]
)

#if os(macOS)
package.targets += [
    .target(name: "AlenaTheme", dependencies: ["MissionControl"], path: "Sources/UI", sources: ["AlenaPalette.swift"]),
    .testTarget(name: "AlenaThemeTests", dependencies: ["AlenaTheme", "MissionControl"], path: "Tests/AlenaThemeTests"),
]
#endif
