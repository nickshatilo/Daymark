// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Daymark", platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "DaymarkCore", path: "Core"),
        .testTarget(name: "DaymarkTests", dependencies: ["DaymarkCore"], path: "Tests"),
    ])
