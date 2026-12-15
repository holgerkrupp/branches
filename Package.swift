// swift-tools-version: 6.0
import PackageDescription

// Headless test harness for the UI-independent parts of the app. The app itself is
// built by gitMenu.xcodeproj, which compiles the same sources.
let package = Package(
    name: "GitMenuArchitecture",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0")
    ],
    targets: [
        .target(name: "IntegrationModels", path: "gitMenu/Models/Integration"),
        .target(name: "GitMenuArchitecture", path: "gitMenu/Models/Architecture"),
        .target(name: "LaunchRouting", path: "gitMenu/Models/Launch"),
        .target(
            name: "ArchitectureServices",
            dependencies: [
                "GitMenuArchitecture",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax")
            ],
            path: "gitMenu/Services/Architecture"
        ),
        .target(name: "ReleaseServices", dependencies: ["ArchitectureServices"], path: "gitMenu/Services/Release"),
        .target(name: "LibraryServices", dependencies: ["ReleaseServices"], path: "gitMenu/Services/Library"),
        .target(name: "KeychainStorage", path: "gitMenu/Support",
            exclude: ["AppIconLocator.swift", "AppPreferences.swift", "CloudLibrary.swift", "CommandKeyMonitor.swift", "PanelBackground.swift", "PersistedWindowSize.swift", "ReleaseTagPrompt.swift", "RemoteRepositoryPrompt.swift", "RepositoryOpenPanel.swift", "RepositoryWebLinks.swift", "TextInputPrompt.swift"], sources: ["KeychainStore.swift"]),
        .target(name: "MCPServices", dependencies: ["ReleaseServices", "LibraryServices"], path: "gitMenu/Services/MCP"),
        .target(name: "AssistantServices", dependencies: ["ReleaseServices"], path: "gitMenu/Services/Assistant"),
        .target(
            name: "ESASubscriptionsKit",
            path: "Packages/ESASubscriptionsKit/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ESASubscriptionsKitTests",
            dependencies: ["ESASubscriptionsKit"],
            path: "Packages/ESASubscriptionsKit/Tests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(name: "GitMenuArchitectureTests", dependencies: ["GitMenuArchitecture", "ArchitectureServices", "ReleaseServices", "IntegrationModels", "LibraryServices", "MCPServices", "KeychainStorage", "AssistantServices", "LaunchRouting"], path: "Tests")
    ],
    swiftLanguageModes: [.v5]
)
