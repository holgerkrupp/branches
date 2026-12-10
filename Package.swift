// swift-tools-version: 6.0
import PackageDescription

// Headless test harness for the UI-independent parts of the app. The app itself is
// built by gitMenu.xcodeproj, which compiles the same sources.
let package = Package(
    name: "GitMenuArchitecture",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "GitMenuArchitecture", path: "gitMenu/Models/Architecture"),
        .target(name: "ArchitectureServices", dependencies: ["GitMenuArchitecture"], path: "gitMenu/Services/Architecture"),
        .testTarget(name: "GitMenuArchitectureTests", dependencies: ["GitMenuArchitecture", "ArchitectureServices"], path: "Tests")
    ],
    swiftLanguageModes: [.v5]
)
