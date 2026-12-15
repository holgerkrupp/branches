#if os(macOS)
import Foundation
import SwiftParser
import SwiftSyntax
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

/// Reads targets from SwiftPM manifests and Xcode project files without running them.
nonisolated public enum ProjectModuleReader {

    // MARK: - Swift Package

    public static func packageModules(manifest: String, path: String) -> [RepositoryModule] {
        let visitor = TargetCallVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: manifest))
        let base = (path as NSString).deletingLastPathComponent

        return visitor.targets.map { target in
            let isTest = target.function == "testTarget"
            let directory = target.path ?? "\(isTest ? "Tests" : "Sources")/\(target.name)"
            let root = join(base, directory)
            let roots = target.sources.isEmpty ? [root] : target.sources.map { join(root, $0) }
            return RepositoryModule(
                name: target.name,
                kind: isTest ? .test : target.function == "executableTarget" ? .executable : .library,
                sourceRoots: roots,
                dependencies: target.dependencies,
                manifestPath: path
            )
        }
    }

    // MARK: - Xcode

    public static func xcodeModules(pbxproj: String, path: String) -> [RepositoryModule] {
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(pbxproj.utf8), options: [], format: nil),
              let root = plist as? [String: Any],
              let objects = root["objects"] as? [String: [String: Any]],
              let projectID = root["rootObject"] as? String,
              let project = objects[projectID] else { return [] }

        // "App.xcodeproj/project.pbxproj" → the folder that holds the project.
        let base = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent

        var paths: [String: String] = [:]
        var pending: [(id: String, prefix: String)] = (project["mainGroup"] as? String).map { [($0, base)] } ?? []
        while let (id, prefix) = pending.popLast() {
            guard paths[id] == nil, let object = objects[id] else { continue }
            let own = object["path"] as? String
            let full = own.map { join((object["sourceTree"] as? String) == "SOURCE_ROOT" ? base : prefix, $0) } ?? prefix
            paths[id] = full
            for child in object["children"] as? [String] ?? [] { pending.append((child, full)) }
        }

        let targetIDs = project["targets"] as? [String] ?? []
        return targetIDs.compactMap { id -> RepositoryModule? in
            guard let target = objects[id], let name = target["name"] as? String else { return nil }
            var roots = (target["fileSystemSynchronizedGroups"] as? [String] ?? []).compactMap { paths[$0] }
            for phaseID in target["buildPhases"] as? [String] ?? [] where objects[phaseID]?["isa"] as? String == "PBXSourcesBuildPhase" {
                for buildFileID in objects[phaseID]?["files"] as? [String] ?? [] {
                    if let reference = objects[buildFileID]?["fileRef"] as? String, let file = paths[reference] {
                        roots.append(file)
                    }
                }
            }
            var dependencies = (target["dependencies"] as? [String] ?? []).compactMap { dependencyID -> String? in
                guard let targetID = objects[dependencyID]?["target"] as? String else { return nil }
                return objects[targetID]?["name"] as? String
            }
            dependencies += (target["packageProductDependencies"] as? [String] ?? []).compactMap {
                objects[$0]?["productName"] as? String
            }

            let type = target["productType"] as? String ?? ""
            let kind: RepositoryModule.Kind = type.contains("test") ? .test
                : type.contains("app-extension") || type.contains("extensionkit") ? .appExtension
                : type.contains("application") ? .app
                : type.contains("tool") ? .executable : .library
            return RepositoryModule(
                name: name,
                kind: kind,
                sourceRoots: Array(Set(roots)).sorted(),
                dependencies: dependencies.sorted(),
                manifestPath: path
            )
        }
    }

    private static func join(_ base: String, _ path: String) -> String {
        var parts: [String] = []
        for part in (base + "/" + path).split(separator: "/") {
            if part == "." { continue }
            if part == "..", !parts.isEmpty { parts.removeLast() } else { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }
}

nonisolated private final class TargetCallVisitor: SyntaxVisitor {
    struct Target {
        let function: String
        let name: String
        let path: String?
        let sources: [String]
        let dependencies: [String]
    }

    private(set) var targets: [Target] = []

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              ["target", "executableTarget", "testTarget"].contains(member.declName.baseName.text),
              let name = argument("name", of: node).flatMap(string),
              // `.target(name:)` inside a `dependencies` array is a reference, not a declaration.
              !isInsideDependencies(node) else {
            return .visitChildren
        }

        let dependencies = argument("dependencies", of: node)?.as(ArrayExprSyntax.self)?.elements.compactMap { element in
            string(element.expression)
                ?? element.expression.as(FunctionCallExprSyntax.self).flatMap { argument("name", of: $0).flatMap(string) }
        } ?? []
        targets.append(Target(
            function: member.declName.baseName.text,
            name: name,
            path: argument("path", of: node).flatMap(string),
            sources: argument("sources", of: node)?.as(ArrayExprSyntax.self)?.elements.compactMap { string($0.expression) } ?? [],
            dependencies: dependencies.sorted()
        ))
        return .skipChildren
    }

    private func argument(_ label: String, of call: FunctionCallExprSyntax) -> ExprSyntax? {
        call.arguments.first { $0.label?.text == label }?.expression
    }

    private func string(_ expression: ExprSyntax) -> String? {
        expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    private func isInsideDependencies(_ node: FunctionCallExprSyntax) -> Bool {
        var parent = node.parent
        while let current = parent {
            if current.as(LabeledExprSyntax.self)?.label?.text == "dependencies" { return true }
            parent = current.parent
        }
        return false
    }
}
#endif
