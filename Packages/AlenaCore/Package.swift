// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "AlenaCore", platforms: [.iOS(.v17), .macOS(.v14)],
  products: [.library(name: "AlenaCore", targets: ["AlenaCore"])],
  targets: [
    .target(name: "AlenaCore", resources: [.process("Media")]), .testTarget(name: "AlenaCoreTests", dependencies: ["AlenaCore"]),
  ])
