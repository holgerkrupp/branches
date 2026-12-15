#if os(macOS)
import Foundation
import SwiftParser
import SwiftSyntax
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

nonisolated public protocol RepositoryAnalyzer: Sendable {
    func analyze(_ snapshot: RepositorySnapshot) async throws -> RepositoryAnalysis
}

/// Parses Swift sources with SwiftSyntax. The parser recovers from invalid code, so a
/// broken file lowers confidence instead of failing the repository.
nonisolated public struct SwiftRepositoryAnalyzer: RepositoryAnalyzer {
    private let snapshots = RepositorySnapshotService()

    public init() {}

    @concurrent
    public func analyze(_ snapshot: RepositorySnapshot) async throws -> RepositoryAnalysis {
        let sources = snapshot.files.filter { $0.path.hasSuffix(".swift") }
        let projects = snapshot.files.filter {
            $0.path.hasSuffix("project.pbxproj") || ($0.path as NSString).lastPathComponent == "Package.swift"
        }
        let contents = try await snapshots.contents(of: sources + projects.filter { !$0.path.hasSuffix(".swift") }, in: snapshot)

        var files: [RepositoryAnalysisFile] = []
        for file in sources {
            try Task.checkCancellation()
            guard let text = contents[file.path] else {
                files.append(RepositoryAnalysisFile(path: file.path, language: "swift", error: "Unreadable file"))
                continue
            }
            files.append(Self.parse(path: file.path, text: text))
        }

        var modules: [RepositoryModule] = []
        for project in projects.sorted(by: { $0.path < $1.path }) {
            guard let text = contents[project.path] else { continue }
            let found = project.path.hasSuffix("project.pbxproj")
                ? ProjectModuleReader.xcodeModules(pbxproj: text, path: project.path)
                : ProjectModuleReader.packageModules(manifest: text, path: project.path)
            for module in found where !modules.contains(where: { $0.name == module.name }) {
                modules.append(module)
            }
        }

        return RepositoryAnalysis(modules: modules.sorted { $0.name < $1.name }, files: files)
    }

    public static func parse(path: String, text: String) -> RepositoryAnalysisFile {
        // Pathologically deep input can overflow the recursive-descent parser's stack.
        var parser = Parser(text, maximumNestingLevel: 128)
        let tree = SourceFileSyntax.parse(from: &parser)
        let visitor = EvidenceVisitor(converter: SourceLocationConverter(fileName: path, tree: tree))
        visitor.walk(tree)
        return RepositoryAnalysisFile(
            path: path,
            language: "swift",
            symbols: visitor.symbols,
            imports: visitor.imports.sorted(),
            references: visitor.references.values.sorted { ($0.line, $0.name) < ($1.line, $1.name) },
            hasSyntaxErrors: tree.hasError
        )
    }
}

nonisolated private final class EvidenceVisitor: SyntaxVisitor {
    private let converter: SourceLocationConverter
    private(set) var symbols: [RepositorySymbol] = []
    private(set) var imports = Set<String>()
    /// Strongest, earliest reference per type name.
    private(set) var references: [String: RepositoryReference] = [:]
    private var functionDepth = 0
    private var typeDepth = 0
    private var genericNames = Set<String>()

    init(converter: SourceLocationConverter) {
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    private func line(_ node: some SyntaxProtocol) -> Int {
        node.startLocation(converter: converter).line
    }

    private func add(_ name: String, _ kind: RepositoryReference.Kind, at node: some SyntaxProtocol) {
        guard let first = name.first, first.isUppercase, !genericNames.contains(name) else { return }
        if let existing = references[name], existing.kind >= kind { return }
        references[name] = RepositoryReference(name: name, kind: kind, line: line(node))
    }

    private func declare(
        _ name: String,
        _ kind: RepositorySymbol.Kind,
        inheritance: InheritanceClauseSyntax?,
        attributes: AttributeListSyntax,
        at node: some SyntaxProtocol
    ) {
        let inherited = inheritance?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        symbols.append(RepositorySymbol(
            name: name,
            kind: kind,
            line: line(node),
            conformances: inherited,
            attributes: attributes.compactMap { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription }
        ))
        for type in inheritance?.inheritedTypes ?? [] {
            if let identifier = type.type.as(IdentifierTypeSyntax.self) {
                add(identifier.name.text, .inheritance, at: type)
            }
        }
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        if let module = node.path.first?.name.text { imports.insert(module) }
        return .skipChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node.name.text, .class, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: ClassDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node.name.text, .struct, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: StructDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node.name.text, .enum, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: EnumDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node.name.text, .protocol, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: ProtocolDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node.name.text, .actor, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: ActorDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = node.extendedType.trimmedDescription
        declare(name, .extension, inheritance: node.inheritanceClause, attributes: node.attributes, at: node)
        add(name, .use, at: node)
        typeDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: ExtensionDeclSyntax) { typeDepth -= 1 }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if typeDepth == 0, functionDepth == 0 {
            declare(node.name.text, .function, inheritance: nil, attributes: node.attributes, at: node)
        }
        functionDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: FunctionDeclSyntax) { functionDepth -= 1 }

    override func visit(_ node: GenericParameterSyntax) -> SyntaxVisitorContinueKind {
        genericNames.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        add(node.name.text, .typeAnnotation, at: node)
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        add(node.baseName.text, .use, at: node)
        return .visitChildren
    }
}
#endif
