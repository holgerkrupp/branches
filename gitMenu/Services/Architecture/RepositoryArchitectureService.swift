#if os(macOS)
import Foundation
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

nonisolated public struct RepositoryArchitectureOptions: Sendable, Hashable {
    /// Upper bound for components, containers included.
    public var maxComponents: Int
    public var maxRelationships: Int
    /// A source folder with more files than this is split by its subfolders.
    public var splitThreshold: Int

    public init(maxComponents: Int = 36, maxRelationships: Int = 80, splitThreshold: Int = 16) {
        self.maxComponents = max(1, maxComponents)
        self.maxRelationships = max(0, maxRelationships)
        self.splitThreshold = max(1, splitThreshold)
    }
}

nonisolated public protocol RepositoryArchitectureServiceProtocol: Sendable {
    func build(
        from snapshot: RepositorySnapshot,
        analysis: RepositoryAnalysis,
        options: RepositoryArchitectureOptions
    ) async throws -> RepositoryArchitecture
}

/// Rule-based, deterministic mapping from repository evidence to logical components:
/// targets become containers, source folders (or roles, in flat layouts) become
/// components, and type references become relationships.
nonisolated public struct DeterministicRepositoryArchitectureService: RepositoryArchitectureServiceProtocol {
    public init() {}

    private enum Role: String, CaseIterable {
        case app, ui, state, service, domain, infrastructure

        var title: String {
            switch self {
            case .app: return "App"
            case .ui: return "UI"
            case .state: return "State"
            case .service: return "Services"
            case .domain: return "Models"
            case .infrastructure: return "Infrastructure"
            }
        }

        var kind: ArchitectureComponentKind {
            switch self {
            case .app: return .app
            case .ui: return .ui
            case .state: return .state
            case .service: return .service
            case .domain: return .domain
            case .infrastructure: return .infrastructure
            }
        }
    }

    private struct Leaf {
        var module: String
        var group: String
        var paths: [String]
        var id: String { "component:\(module)/\(group)" }
    }

    private static let otherGroup = "Other"
    private static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "ts", "tsx", "js", "jsx", "kt", "java", "rs", "go",
        "py", "rb", "php", "cs", "scala", "sh"
    ]

    @concurrent
    public func build(
        from snapshot: RepositorySnapshot,
        analysis: RepositoryAnalysis,
        options: RepositoryArchitectureOptions = .init()
    ) async throws -> RepositoryArchitecture {
        try Task.checkCancellation()
        let analyzed = Dictionary(analysis.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        // Swift evidence wins; other repositories fall back to their directory structure.
        let isSwift = !analysis.files.isEmpty
        let sources = snapshot.files.map(\.path).filter { path in
            isSwift ? analyzed[path] != nil && (path as NSString).lastPathComponent != "Package.swift"
                : Self.sourceExtensions.contains((path as NSString).pathExtension.lowercased())
        }.sorted()

        var leaves = Self.group(sources, modules: analysis.modules, analyzed: analyzed, options: options)
        Self.limit(&leaves, to: options.maxComponents)

        let moduleKinds = Dictionary(analysis.modules.map { ($0.name, $0.kind) }, uniquingKeysWith: { first, _ in first })
        var components: [ArchitectureComponent] = []
        var componentForPath: [String: String] = [:]
        var componentForModule: [String: String] = [:]

        for (module, members) in Dictionary(grouping: leaves.values, by: \.module).sorted(by: { $0.key < $1.key }) {
            let kind = moduleKinds[module]
            let moduleID = "module:\(module)"
            let allPaths = members.flatMap(\.paths).sorted()
            componentForModule[module] = moduleID

            if members.count == 1 || kind == .test {
                for path in allPaths { componentForPath[path] = moduleID }
                components.append(ArchitectureComponent(
                    id: moduleID,
                    name: module,
                    kind: kind == .test ? .test : kind == .app ? .app : .module,
                    summary: Self.describe(paths: allPaths, analyzed: analyzed),
                    sourcePaths: allPaths,
                    layer: Self.layer(for: kind)
                ))
                continue
            }

            components.append(ArchitectureComponent(
                id: moduleID,
                name: module,
                kind: .group,
                summary: "\(Self.layer(for: kind).capitalized) with \(allPaths.count) source files",
                sourcePaths: allPaths,
                layer: Self.layer(for: kind)
            ))
            for leaf in members.sorted(by: { $0.group < $1.group }) {
                let paths = leaf.paths.sorted()
                for path in paths { componentForPath[path] = leaf.id }
                let role = Self.role(ofGroup: leaf.group, paths: paths, analyzed: analyzed)
                components.append(ArchitectureComponent(
                    id: leaf.id,
                    name: leaf.group,
                    kind: leaf.group == Self.otherGroup ? .group : role?.kind ?? .module,
                    summary: Self.describe(paths: paths, analyzed: analyzed),
                    sourcePaths: paths,
                    parentID: moduleID,
                    layer: role?.rawValue ?? "unknown"
                ))
            }
        }

        if components.isEmpty {
            components = [ArchitectureComponent(
                id: "component:repository",
                name: snapshot.rootURL.lastPathComponent,
                kind: .group,
                summary: "No source files were recognized.",
                sourcePaths: snapshot.files.map(\.path).sorted()
            )]
        }

        let relationships = Self.relationships(
            files: analysis.files,
            componentForPath: componentForPath,
            componentForModule: componentForModule,
            modules: analysis.modules,
            parents: Dictionary(uniqueKeysWithValues: components.compactMap { component in
                component.parentID.map { (component.id, $0) }
            }),
            limit: options.maxRelationships
        )

        return RepositoryArchitecture(
            repositoryID: snapshot.repositoryID,
            revision: snapshot.revision,
            summary: Self.summary(snapshot: snapshot, analysis: analysis, components: components, sourceCount: sources.count),
            components: components,
            relationships: relationships
        )
    }

    // MARK: - Grouping

    private static func group(
        _ sources: [String],
        modules: [RepositoryModule],
        analyzed: [String: RepositoryAnalysisFile],
        options: RepositoryArchitectureOptions
    ) -> [String: Leaf] {
        // The most specific source root wins.
        let roots = modules.flatMap { module in module.sourceRoots.map { (root: $0, module: module.name) } }
            .sorted { ($0.root.count, $1.module) > ($1.root.count, $0.module) }

        var members: [String: [(path: String, folders: [String])]] = [:]
        for path in sources {
            var module: String?
            var relative = path
            if let match = roots.first(where: { path == $0.root || path.hasPrefix($0.root.isEmpty ? "" : $0.root + "/") }) {
                module = match.module
                relative = path == match.root || match.root.isEmpty ? path : String(path.dropFirst(match.root.count + 1))
            }
            var folders = relative.split(separator: "/").dropLast().map(String.init)
            if module == nil {
                if folders.count > 1, ["sources", "src", "tests"].contains(folders[0].lowercased()) {
                    module = folders[1]
                    folders.removeFirst(2)
                } else if let first = folders.first {
                    module = first
                    folders.removeFirst()
                } else {
                    module = "Repository"
                }
            }
            members[module!, default: []].append((path, folders))
        }

        var leaves: [String: Leaf] = [:]
        for (module, files) in members {
            let topCounts = Dictionary(grouping: files, by: { $0.folders.first ?? "" }).mapValues(\.count)
            for file in files {
                var group: String
                if let top = file.folders.first {
                    group = top
                    if topCounts[top]! > options.splitThreshold, file.folders.count > 1 {
                        group += "/" + file.folders[1]
                    }
                } else {
                    group = role(ofFile: file.path, analyzed: analyzed[file.path])?.title ?? "Core"
                }
                let leaf = Leaf(module: module, group: group, paths: [])
                leaves[leaf.id, default: leaf].paths.append(file.path)
            }
        }
        return leaves
    }

    /// Folds the smallest leaves into "Other", then whole modules, until the graph fits.
    private static func limit(_ leaves: inout [String: Leaf], to maximum: Int) {
        func componentCount() -> Int {
            let modules = Dictionary(grouping: leaves.values, by: \.module)
            return modules.values.reduce(0) { $0 + ($1.count > 1 ? $1.count + 1 : 1) }
        }

        while componentCount() > maximum {
            let candidates = Dictionary(grouping: leaves.values, by: \.module).values
                .filter { $0.count > 2 }
                .flatMap { $0 }
                .filter { $0.group != otherGroup }
                .sorted { ($0.paths.count, $0.id) < ($1.paths.count, $1.id) }
            guard let smallest = candidates.first else { break }
            let siblings = candidates.filter { $0.module == smallest.module }.prefix(2)
            var other = leaves["component:\(smallest.module)/\(otherGroup)"] ?? Leaf(module: smallest.module, group: otherGroup, paths: [])
            // Fold two at once the first time so every step reduces the count.
            for leaf in siblings.prefix(leaves[other.id] == nil ? 2 : 1) {
                other.paths += leaf.paths
                leaves[leaf.id] = nil
            }
            leaves[other.id] = other
        }

        while componentCount() > maximum {
            let modules = Dictionary(grouping: leaves.values, by: \.module)
            guard let (name, members) = modules.filter({ $0.value.count > 1 })
                .max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { break }
            for leaf in members { leaves[leaf.id] = nil }
            let merged = Leaf(module: name, group: name, paths: members.flatMap(\.paths))
            leaves[merged.id] = merged
        }

        while componentCount() > maximum, maximum > 1 {
            let smallest = leaves.values
                .filter { $0.module != "Other modules" }
                .sorted { ($0.paths.count, $0.id) < ($1.paths.count, $1.id) }
            guard smallest.count > 1 else { break }
            var other = leaves.values.first { $0.module == "Other modules" }
                ?? Leaf(module: "Other modules", group: "Other modules", paths: [])
            for leaf in smallest.prefix(other.paths.isEmpty ? 2 : 1) {
                other.paths += leaf.paths
                leaves[leaf.id] = nil
            }
            leaves[other.id] = other
        }
    }

    // MARK: - Classification

    private static func role(ofFile path: String, analyzed: RepositoryAnalysisFile?) -> Role? {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let conformances = Set(analyzed?.symbols.flatMap(\.conformances) ?? [])
        let attributes = Set(analyzed?.symbols.flatMap(\.attributes) ?? [])

        if conformances.contains("App") || attributes.contains("main") || stem.hasSuffix("AppDelegate") { return .app }
        if !conformances.isDisjoint(with: ["View", "NSViewRepresentable", "UIViewRepresentable", "NSView", "UIView", "NSViewController", "UIViewController", "ViewModifier"])
            || ["View", "Screen", "Window", "Controller"].contains(where: stem.hasSuffix) { return .ui }
        if attributes.contains("Observable") || conformances.contains("ObservableObject")
            || ["Store", "ViewModel", "State"].contains(where: stem.hasSuffix) { return .state }
        if ["Service", "Services", "Client", "Manager", "Repository", "Provider", "Engine", "Analyzer"].contains(where: stem.hasSuffix) { return .service }
        if ["Cache", "Database", "Keychain", "Monitor", "Persistence"].contains(where: stem.contains) { return .infrastructure }
        if analyzed?.symbols.contains(where: { $0.kind == .struct || $0.kind == .enum }) == true { return .domain }
        return nil
    }

    private static func role(ofGroup group: String, paths: [String], analyzed: [String: RepositoryAnalysisFile]) -> Role? {
        let words: [(Role, [String])] = [
            (.ui, ["view", "ui", "screen", "component", "page"]),
            (.state, ["store", "state", "viewmodel"]),
            (.service, ["service", "api", "networking", "client"]),
            (.domain, ["model", "domain", "entit"]),
            (.infrastructure, ["support", "util", "helper", "persistence", "database", "infrastructure", "extension"]),
            (.app, ["app"])
        ]
        // The innermost folder name is the most specific hint.
        for part in group.lowercased().split(separator: "/").reversed() {
            if let match = words.first(where: { _, hints in hints.contains { part.hasPrefix($0) || part.hasSuffix($0) } }) {
                return match.0
            }
        }
        var votes: [Role: Int] = [:]
        for path in paths {
            if let role = role(ofFile: path, analyzed: analyzed[path]) { votes[role, default: 0] += 1 }
        }
        return Role.allCases.max { (votes[$0] ?? 0) < (votes[$1] ?? 0) }.flatMap { votes[$0] == nil ? nil : $0 }
    }

    private static func layer(for kind: RepositoryModule.Kind?) -> String {
        switch kind {
        case .app: return "application"
        case .library: return "library"
        case .executable: return "command line tool"
        case .test: return "tests"
        case .appExtension: return "extension"
        case nil: return "folder"
        }
    }

    private static func describe(paths: [String], analyzed: [String: RepositoryAnalysisFile]) -> String {
        let types = paths.flatMap { analyzed[$0]?.symbols.filter { $0.kind != .extension && $0.kind != .function } ?? [] }
            .map(\.name)
        let files = "\(paths.count) file\(paths.count == 1 ? "" : "s")"
        guard !types.isEmpty else { return files }
        let shown = types.sorted().prefix(6).joined(separator: ", ")
        return "\(files) · \(shown)\(types.count > 6 ? " and \(types.count - 6) more" : "")"
    }

    // MARK: - Relationships

    private struct Link {
        var kind: RepositoryReference.Kind = .use
        var names = Set<String>()
        var paths = Set<String>()
        var declared = false
    }

    private static func relationships(
        files: [RepositoryAnalysisFile],
        componentForPath: [String: String],
        componentForModule: [String: String],
        modules: [RepositoryModule],
        parents: [String: String],
        limit: Int
    ) -> [ArchitectureRelationship] {
        // Where each type is declared. Names declared in several components are ambiguous.
        var declarations: [String: Set<String>] = [:]
        for file in files {
            guard let component = componentForPath[file.path] else { continue }
            for symbol in file.symbols where symbol.kind != .extension && symbol.kind != .function {
                declarations[symbol.name, default: []].insert(component)
            }
        }

        var links: [[String]: Link] = [:]
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard let source = componentForPath[file.path] else { continue }
            for reference in file.references {
                guard let owners = declarations[reference.name], owners.count == 1, let target = owners.first,
                      target != source else { continue }
                var link = links[[source, target], default: Link()]
                link.kind = max(link.kind, reference.kind)
                link.names.insert(reference.name)
                link.paths.insert(file.path)
                links[[source, target]] = link
            }
        }

        // Dependencies the manifests declare between modules.
        for module in modules {
            for dependency in module.dependencies {
                guard let source = componentForModule[module.name], let target = componentForModule[dependency],
                      source != target else { continue }
                var link = links[[source, target], default: Link()]
                link.declared = true
                link.paths.insert(module.manifestPath)
                links[[source, target]] = link
            }
        }

        let strongest = links.sorted { lhs, rhs in
            let left = (lhs.value.declared ? 1 : 0, lhs.value.names.count)
            let right = (rhs.value.declared ? 1 : 0, rhs.value.names.count)
            return left != right ? left > right : lhs.key.lexicographicallyPrecedes(rhs.key)
        }
        .filter { parents[$0.key[0]] != $0.key[1] && parents[$0.key[1]] != $0.key[0] }
        .prefix(limit)

        return strongest.map { key, link in
            let names = link.names.sorted()
            let explanation = names.isEmpty
                ? "Declared target dependency"
                : "Uses " + names.prefix(5).joined(separator: ", ") + (names.count > 5 ? " and \(names.count - 5) more" : "")
            let kind: ArchitectureRelationshipKind = link.kind == .inheritance ? .conformsTo
                : link.declared || link.kind == .typeAnnotation ? .dependsOn : .references
            return ArchitectureRelationship(
                id: "relationship:\(key[0])->\(key[1])",
                sourceID: key[0],
                targetID: key[1],
                kind: kind,
                explanation: explanation,
                evidencePaths: link.paths.sorted()
            )
        }
        .sorted { $0.id < $1.id }
    }

    private static func summary(
        snapshot: RepositorySnapshot,
        analysis: RepositoryAnalysis,
        components: [ArchitectureComponent],
        sourceCount: Int
    ) -> String {
        var parts = ["\(sourceCount) source files in \(components.filter { $0.parentID == nil }.count) modules"]
        let imports = Dictionary(grouping: analysis.files.flatMap(\.imports), by: { $0 }).mapValues(\.count)
        let own = Set(analysis.modules.map(\.name))
        let frameworks = imports.filter { !own.contains($0.key) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(6).map(\.key)
        if !frameworks.isEmpty { parts.append("imports " + frameworks.joined(separator: ", ")) }
        if let readme = snapshot.documents.first(where: { ($0.path as NSString).lastPathComponent.lowercased().hasPrefix("readme") }),
           let line = readme.text.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { $0.count > 20 && !"#!<[|-=`>".contains($0.first!) }) {
            parts.append(String(line.prefix(240)))
        }
        return parts.joined(separator: " · ")
    }
}
public typealias RepositoryArchitectureService = DeterministicRepositoryArchitectureService
#endif
