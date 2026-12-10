import Foundation
import XCTest
@testable import ArchitectureServices
@testable import GitMenuArchitecture

final class RepositoryAnalysisTests: XCTestCase {
    func testParsesDeclarationsConformancesImportsAndTypeRelationships() {
        let file = SwiftRepositoryAnalyzer.parse(path: "A.swift", text: """
        import SwiftUI
        // struct Commented: Service {}
        protocol Service {}
        @Observable final class Store: Service {
            let client: Client
            init(cache: Cache) { self.client = Client(); _ = "struct InString {}" }
        }
        extension Store: Sendable {}
        func helper() {}
        """)

        XCTAssertEqual(file.imports, ["SwiftUI"])
        XCTAssertEqual(file.symbols.map(\.name), ["Service", "Store", "Store", "helper"])
        XCTAssertEqual(file.symbols[1].conformances, ["Service"])
        XCTAssertEqual(file.symbols[1].attributes, ["Observable"])
        let references = Dictionary(uniqueKeysWithValues: file.references.map { ($0.name, $0.kind) })
        XCTAssertEqual(references["Service"], .inheritance)
        XCTAssertEqual(references["Client"], .typeAnnotation)
        XCTAssertEqual(references["Cache"], .typeAnnotation)
        XCTAssertNil(references["Commented"])
        XCTAssertNil(references["InString"])
        XCTAssertFalse(file.hasSyntaxErrors)
    }

    func testMalformedSwiftStillYieldsEvidence() {
        let file = SwiftRepositoryAnalyzer.parse(path: "Broken.swift", text: "struct Good {}\nclass Broken {\n  func f( {\n")

        XCTAssertTrue(file.hasSyntaxErrors)
        XCTAssertEqual(Array(file.symbols.map(\.name).prefix(2)), ["Good", "Broken"])
    }

    func testReadsPackageAndXcodeTargets() {
        let package = ProjectModuleReader.packageModules(manifest: """
        let package = Package(name: "P", targets: [
            .target(name: "Core"),
            .executableTarget(name: "Tool", dependencies: ["Core", .target(name: "Other")], path: "cli"),
            .testTarget(name: "CoreTests", dependencies: ["Core"])
        ])
        """, path: "Package.swift")
        XCTAssertEqual(package.map(\.name), ["Core", "Tool", "CoreTests"])
        XCTAssertEqual(package.map(\.sourceRoots), [["Sources/Core"], ["cli"], ["Tests/CoreTests"]])
        XCTAssertEqual(package[1].dependencies, ["Core", "Other"])
        XCTAssertEqual(package[2].kind, .test)

        let project = ProjectModuleReader.xcodeModules(pbxproj: """
        { rootObject = P; objects = {
            P = { isa = PBXProject; mainGroup = G; targets = (T); };
            G = { isa = PBXGroup; children = (S, F); sourceTree = "<group>"; };
            S = { isa = PBXFileSystemSynchronizedRootGroup; path = App; sourceTree = "<group>"; };
            F = { isa = PBXFileReference; path = Extra.swift; sourceTree = "<group>"; };
            T = { isa = PBXNativeTarget; name = Demo; productType = "com.apple.product-type.application";
                  fileSystemSynchronizedGroups = (S); buildPhases = (B); };
            B = { isa = PBXSourcesBuildPhase; files = (BF); };
            BF = { isa = PBXBuildFile; fileRef = F; };
        }; }
        """, path: "ios/Demo.xcodeproj/project.pbxproj")
        XCTAssertEqual(project, [RepositoryModule(
            name: "Demo", kind: .app, sourceRoots: ["ios/App", "ios/Extra.swift"],
            manifestPath: "ios/Demo.xcodeproj/project.pbxproj"
        )])
    }

    private let appLayout = [
        "README.md": "# Demo\nA demo application used by the analyzer tests.",
        "Package.swift": """
        let package = Package(name: "Demo", targets: [
            .executableTarget(name: "Demo", dependencies: ["Core"]),
            .target(name: "Core"),
            .testTarget(name: "CoreTests", dependencies: ["Core"])
        ])
        """,
        "Sources/Demo/DemoApp.swift": "@main struct DemoApp: App { let store = Store() }",
        "Sources/Demo/Views/RootView.swift": "import SwiftUI\nstruct RootView: View { let store: Store }",
        "Sources/Demo/Stores/Store.swift": "import Core\n@Observable final class Store { let service = ItemService() }",
        "Sources/Core/Models/Item.swift": "public struct Item {}",
        "Sources/Core/Services/ItemService.swift": "public struct ItemService { func all() -> [Item] { [] } }",
        "Tests/CoreTests/ItemTests.swift": "import Core\nfinal class ItemTests { let item = Item() }"
    ]

    private func architecture(for files: [String: String], options: RepositoryArchitectureOptions = .init()) async throws -> (RepositorySnapshot, RepositoryArchitecture) {
        let repository = try await TemporaryRepository(files: files)
        defer { repository.remove() }
        let snapshot = try await RepositorySnapshotService().snapshot(at: repository.url)
        let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
        let architecture = try await DeterministicRepositoryArchitectureService()
            .build(from: snapshot, analysis: analysis, options: options)
        return (snapshot, architecture)
    }

    func testBuildsLayeredArchitectureWithStableIDsAndEvidence() async throws {
        let (snapshot, architecture) = try await architecture(for: appLayout)

        XCTAssertEqual(architecture.integrityIssues(), [])
        XCTAssertEqual(architecture.components.map(\.id), [
            "module:Core", "component:Core/Models", "component:Core/Services",
            "module:CoreTests",
            "module:Demo", "component:Demo/App", "component:Demo/Stores", "component:Demo/Views"
        ])
        XCTAssertEqual(architecture.components.first { $0.name == "Views" }?.kind, .ui)
        XCTAssertEqual(architecture.components.first { $0.name == "CoreTests" }?.kind, .test)
        let relationships = Set(architecture.relationships.map { "\($0.sourceID) \($0.targetID)" })
        XCTAssertTrue(relationships.contains("component:Demo/Views component:Demo/Stores"))
        XCTAssertTrue(relationships.contains("component:Demo/Stores component:Core/Services"))
        XCTAssertTrue(relationships.contains("module:Demo module:Core"))
        let paths = Set(snapshot.files.map(\.path))
        XCTAssertTrue(architecture.components.allSatisfy { !$0.sourcePaths.isEmpty && $0.sourcePaths.allSatisfy(paths.contains) })
        XCTAssertTrue(architecture.relationships.allSatisfy { !$0.evidencePaths.isEmpty })
        XCTAssertTrue(architecture.summary.contains("A demo application"))
    }

    func testOutputIsDeterministic() async throws {
        let repository = try await TemporaryRepository(files: appLayout)
        defer { repository.remove() }
        let snapshot = try await RepositorySnapshotService().snapshot(at: repository.url)

        var encoded: [Data] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for _ in 0..<5 {
            let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
            let result = try await DeterministicRepositoryArchitectureService().build(from: snapshot, analysis: analysis)
            encoded.append(try encoder.encode(result))
        }
        XCTAssertEqual(Set(encoded).count, 1)
    }

    func testGraphSizeIsLimited() async throws {
        var files: [String: String] = [:]
        for index in 0..<60 { files["Sources/App/Feature\(index)/Type\(index).swift"] = "struct Type\(index) {}" }
        for index in 0..<20 { files["Module\(index)/File\(index).swift"] = "struct Extra\(index) {}" }

        let (_, architecture) = try await architecture(for: files, options: .init(maxComponents: 12))

        XCTAssertLessThanOrEqual(architecture.components.count, 12)
        XCTAssertEqual(architecture.integrityIssues(), [])
        XCTAssertEqual(Set(architecture.components.flatMap(\.sourcePaths)).count, 80)
    }

    func testNonSwiftRepositoriesFallBackToDirectories() async throws {
        let (_, architecture) = try await architecture(for: [
            "package.json": "{}",
            "src/api/server.ts": "export {}",
            "src/web/page.tsx": "export {}",
            "README.md": "# Web"
        ])

        XCTAssertEqual(architecture.integrityIssues(), [])
        XCTAssertEqual(architecture.components.map(\.name).sorted(), ["api", "web"])
    }

    func testAnalyzesThisRepositoryOffline() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let snapshot = try await RepositorySnapshotService().snapshot(at: root, revision: "HEAD")
        let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
        let architecture = try await DeterministicRepositoryArchitectureService().build(from: snapshot, analysis: analysis)

        XCTAssertEqual(architecture.integrityIssues(), [])
        XCTAssertTrue(analysis.modules.contains { $0.name == "gitMenu" && $0.kind == .app })
        XCTAssertTrue(analysis.files.flatMap(\.symbols).contains { $0.name == "GitMenuStore" })
        XCTAssertTrue((5...36).contains(architecture.components.count))
        XCTAssertFalse(architecture.relationships.isEmpty)
        if ProcessInfo.processInfo.environment["PRINT_ARCHITECTURE"] != nil {
            print(ArchitectureExporter.mermaid(for: architecture))
            print(architecture.summary)
        }
    }
}
