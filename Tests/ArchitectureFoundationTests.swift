import Foundation
import XCTest
@testable import GitMenuArchitecture
@testable import ArchitectureServices

final class ArchitectureFoundationTests: XCTestCase {
    func testArchitectureExportersPreserveNodesAndRelationships() throws {
        let source = ArchitectureComponent(id: "source", name: "Source \"App\"", kind: .app)
        let target = ArchitectureComponent(id: "target", name: "Target", kind: .service)
        let architecture = RepositoryArchitecture(
            repositoryID: "/tmp/repository",
            revision: "head",
            components: [target, source],
            relationships: [
                ArchitectureRelationship(id: "source-target", sourceID: "source", targetID: "target", kind: .dependsOn)
            ]
        )

        let json = try ArchitectureExporter.data(for: architecture, format: .json)
        let decoded = try JSONDecoder().decode(RepositoryArchitecture.self, from: json)
        XCTAssertEqual(decoded, architecture)

        let plantUML = ArchitectureExporter.plantUML(for: architecture)
        XCTAssertTrue(plantUML.contains("@startuml"))
        XCTAssertTrue(plantUML.contains("Source \\\"App\\\""))
        XCTAssertTrue(plantUML.contains("-->"))

        let mermaid = ArchitectureExporter.mermaid(for: architecture)
        XCTAssertTrue(mermaid.contains("flowchart TD"))
        XCTAssertTrue(mermaid.contains("<br/>"))

        let graphviz = ArchitectureExporter.graphviz(for: architecture)
        XCTAssertTrue(graphviz.contains("digraph Architecture"))
        XCTAssertTrue(graphviz.contains("[label="))
    }
}
