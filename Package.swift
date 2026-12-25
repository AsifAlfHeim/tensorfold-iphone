// swift-tools-version:5.9
// MissionControl is the platform-neutral core of Alena: models, the HTTPS client, failover resolution, Duo layout
// posture and Event Packet export. The app compiles the same files as part of its own target (project.yml takes
// everything under Sources), so `swift test` on a Mac exercises the code that ships. SwiftUI lives in Sources/UI.
import PackageDescription

let package = Package(
    name: "Alena",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "MissionControl", targets: ["MissionControl"]),
    ],
    targets: [
        .target(name: "MissionControl", path: "Sources/MissionControl"),
        .testTarget(name: "MissionControlTests", dependencies: ["MissionControl"], path: "Tests/MissionControlTests"),
    ],
    swiftLanguageVersions: [.v5]
)
