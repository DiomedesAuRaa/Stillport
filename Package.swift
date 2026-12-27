// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Stillport", platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "Stillport", path: "Sources")
  ])
