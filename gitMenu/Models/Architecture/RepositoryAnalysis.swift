import Foundation

/// Intermediate, evidence-backed result of static analysis. Not UI nodes.
nonisolated public struct RepositoryAnalysis: Codable, Hashable, Sendable {
    /// Bump when analysis or graph rules change so cached results are rebuilt.
    public static let analyzerVersion = 2

    public let modules: [RepositoryModule]
    public let files: [RepositoryAnalysisFile]

    public init(modules: [RepositoryModule] = [], files: [RepositoryAnalysisFile] = []) {
        self.modules = modules
        self.files = files
    }

    public var failedFileCount: Int { files.filter { $0.error != nil }.count }
}

/// A target or package product declared by the project metadata.
nonisolated public struct RepositoryModule: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case app, library, executable, test, appExtension }

    public let name: String
    public let kind: Kind
    /// Repository-relative directories or files that belong to the module.
    public let sourceRoots: [String]
    public let dependencies: [String]
    /// Manifest that declared the module.
    public let manifestPath: String

    public var id: String { name }

    public init(name: String, kind: Kind, sourceRoots: [String], dependencies: [String] = [], manifestPath: String) {
        self.name = name
        self.kind = kind
        self.sourceRoots = sourceRoots
        self.dependencies = dependencies
        self.manifestPath = manifestPath
    }
}

nonisolated public struct RepositorySymbol: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case `class`, `struct`, `enum`, `protocol`, `actor`, `function`, `extension` }

    public let name: String
    public let kind: Kind
    public let line: Int
    /// Inherited types and protocol conformances as written.
    public let conformances: [String]
    public let attributes: [String]

    public init(name: String, kind: Kind, line: Int, conformances: [String] = [], attributes: [String] = []) {
        self.name = name
        self.kind = kind
        self.line = line
        self.conformances = conformances
        self.attributes = attributes
    }
}

nonisolated public struct RepositoryReference: Codable, Hashable, Sendable {
    /// Ordered from weakest to strongest evidence of a dependency.
    public enum Kind: Int, Codable, Sendable, Comparable {
        case use, typeAnnotation, inheritance

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let name: String
    public let kind: Kind
    public let line: Int

    public init(name: String, kind: Kind, line: Int) {
        self.name = name
        self.kind = kind
        self.line = line
    }
}

nonisolated public struct RepositoryAnalysisFile: Codable, Hashable, Sendable, Identifiable {
    public let path: String
    public let language: String
    public let symbols: [RepositorySymbol]
    public let imports: [String]
    public let references: [RepositoryReference]
    /// `true` when the parser had to recover from invalid syntax.
    public let hasSyntaxErrors: Bool
    public let error: String?

    public var id: String { path }

    public init(
        path: String,
        language: String,
        symbols: [RepositorySymbol] = [],
        imports: [String] = [],
        references: [RepositoryReference] = [],
        hasSyntaxErrors: Bool = false,
        error: String? = nil
    ) {
        self.path = path
        self.language = language
        self.symbols = symbols
        self.imports = imports
        self.references = references
        self.hasSyntaxErrors = hasSyntaxErrors
        self.error = error
    }
}
