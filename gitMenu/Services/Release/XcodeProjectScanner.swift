import Foundation
#if os(macOS) && SWIFT_PACKAGE
import ArchitectureServices
#endif

/// Reads the bundle identifiers of a repository's Xcode projects, to find its App Store app.
nonisolated public enum XcodeProjectScanner {
    /// Enough for any project; keeps a huge repository from being read file by file.
    public static let maximumFiles = 12

    /// Project files, configuration files and property lists, without dependencies.
    public static func isRelevant(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        let skipped: Set<Substring> = ["Pods", "Carthage", ".build", "DerivedData", "node_modules", "SourcePackages", "vendor"]
        guard let name = parts.last, !parts.contains(where: skipped.contains) else { return false }
        return name == "project.pbxproj" || name.hasSuffix(".xcconfig") || name.hasSuffix("Info.plist")
    }

    /// Project files first, then the ones nearest to the top.
    public static func choose(_ paths: [String]) -> [String] {
        func rank(_ path: String) -> (Int, Int, String) {
            (path.hasSuffix(".pbxproj") ? 0 : 1, path.count { $0 == "/" }, path)
        }
        return Array(paths.filter(isRelevant).sorted { rank($0) < rank($1) }.prefix(maximumFiles))
    }

    /// Identifiers written out in full; ones built from variables are skipped.
    public static func identifiers(in text: String) -> Set<String> {
        let patterns = [
            #"PRODUCT_BUNDLE_IDENTIFIER(?:\[[^\]\n]*\])?"?[ \t]*=[ \t]*"?([A-Za-z0-9._-]+)"?[ \t]*(?:;|//|$)"#,
            #"<key>CFBundleIdentifier</key>\s*<string>([A-Za-z0-9._-]+)</string>"#
        ]
        var found: Set<String> = []
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { continue }
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { found.insert(String(text[range])) }
            }
        }
        return found
    }

    /// The apps of the account that one of the identifiers belongs to.
    public static func matches(_ identifiers: Set<String>, in apps: [AppStoreApp]) -> [AppStoreApp] {
        let wanted = Set(identifiers.map { $0.lowercased() })
        return apps.filter { wanted.contains($0.bundleID.lowercased()) }
    }

    #if os(macOS)
    /// The committed project files of a local copy.
    @concurrent
    public static func identifiers(at url: URL, reference: String) async -> Set<String> {
        await files(at: url, reference: reference).reduce(into: []) { $0.formUnion(identifiers(in: $1)) }
    }

    /// Contents of the committed project files of a local copy.
    @concurrent
    public static func files(at url: URL, reference: String) async -> [String] {
        let git = GitCommandRunner()
        guard let listing = try? await git.string(["ls-tree", "-r", "-z", "--name-only", reference], in: url) else { return [] }
        var texts: [String] = []
        for path in choose(listing.split(separator: "\0").map(String.init)) {
            if let text = try? await git.string(["show", "\(reference):\(path)"], in: url) { texts.append(text) }
        }
        return texts
    }
    #endif
}
