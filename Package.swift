// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Daymark", platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(
            name: "DaymarkCore", path: ".",
            exclude: [
                "App", "Scheduling", "Watch", "Companion", "WatchWidgets", "Widgets", "Share", "Integration", "Tests", "Tools",
                "Docs", "Daymark.xcodeproj",
                "Mac.xcassets", "Mobile.xcassets", "README.md", "LICENSE", "Daymark.entitlements",
                "Mobile.entitlements", "Info.plist", "project.yml",
            ], sources: ["Core", "Shared"]),
        .testTarget(name: "DaymarkTests", dependencies: ["DaymarkCore"], path: "Tests"),
    ])
