import Foundation
#if os(macOS) && SWIFT_PACKAGE
import ArchitectureServices
#endif

/// How the commit of a release was identified.
nonisolated public enum ReleaseSource: Equatable, Sendable {
    case tag
    case commitMessage
    case projectFile
}

/// Fallbacks for releases without a tag. Both only look at recent history.
nonisolated public struct ReleaseCommitFinder: Sendable {
    private static let messageLimit = 500
    private static let projectChangeLimit = 60

    public init() {}

    #if os(macOS)
    private let git = GitCommandRunner()

    public func find(version: String, on reference: String, in url: URL) async -> (commit: String, source: ReleaseSource)? {
        if let commit = await commitNaming(version, on: reference, in: url) { return (commit, .commitMessage) }
        if let commit = await commitSetting(version, on: reference, in: url) { return (commit, .projectFile) }
        return nil
    }

    /// The newest commit whose subject announces the version.
    private func commitNaming(_ version: String, on reference: String, in url: URL) async -> String? {
        guard let log = try? await git.string(
            ["log", "-n", String(Self.messageLimit), "--pretty=format:%H%x1f%s", reference], in: url
        ) else { return nil }
        let matches = Self.matcher(for: version)

        for line in log.split(separator: "\n") {
            let fields = line.split(separator: "\u{1F}", maxSplits: 1).map(String.init)
            if fields.count == 2, matches(fields[1]) { return fields[0] }
        }
        return nil
    }

    #endif

    /// Matches subjects such as "Release 1.2", "v1.2 (14)" or "Bump version to 1.2",
    /// but not a dependency update or a mere reference to an older version.
    public static func matcher(for version: String) -> (String) -> Bool {
        // "1.2" may be written "1.2.0", but must not match "1.2.1" or "11.2".
        let number = "v?" + NSRegularExpression.escapedPattern(for: version) + #"(?:\.0)*(?![\w]|\.\d)"#
        let patterns = [
            // At the start, optionally after a "chore(release):" style prefix.
            #"^\s*(?:\w+(?:\([^)]*\))?!?:\s*)?\[?(?:(?:prepare\s+(?:for\s+)?)?release(?:\s+version)?\s+|version\s+|bump(?:\s+version)?(?:\s+to)?\s+)?"# + number,
            // After wording that sets or ships a version.
            #"\b(?:release|bump(?:ed)?\s+to|(?:bump|set|update|increase|raise)d?\s+(?:the\s+)?(?:app\s+|marketing\s+)?version(?:\s+number)?\s+to)\s+"# + number
        ]
        let expressions = patterns.compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
        return { subject in
            let range = NSRange(subject.startIndex..., in: subject)
            return expressions.contains { $0.firstMatch(in: subject, range: range) != nil }
        }
    }

    #if os(macOS)
    /// The commit that changed an Xcode project, xcconfig or Info.plist to the version.
    private func commitSetting(_ version: String, on reference: String, in url: URL) async -> String? {
        guard let log = try? await git.string([
            "log", "-n", String(Self.projectChangeLimit), "-p", "--unified=1", "--no-ext-diff", "--no-textconv",
            "--pretty=format:%x1e%H", reference, "--", "*.pbxproj", "*.xcconfig", "*Info.plist"
        ], in: url) else { return nil }

        // Oldest first: a target added later may repeat the version without changing it.
        for record in log.split(separator: "\u{1E}").reversed() {
            let lines = record.split(separator: "\n", omittingEmptySubsequences: false)
            guard let commit = lines.first else { continue }
            let changes = Self.versionChanges(in: lines.dropFirst())
            if changes.added.contains(version), !changes.removed.contains(version) { return String(commit) }
        }
        return nil
    }

    private static func versionChanges(in patch: ArraySlice<Substring>) -> (added: Set<String>, removed: Set<String>) {
        var added: Set<String> = [], removed: Set<String> = []
        var followsPlistKey = false

        for line in patch {
            let text = line.dropFirst().trimmingCharacters(in: .whitespaces)
            var value: String?
            if text.hasPrefix("MARKETING_VERSION"), let equals = text.firstIndex(of: "=") {
                value = text[text.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \";"))
            } else if followsPlistKey, text.hasPrefix("<string>"), text.hasSuffix("</string>") {
                value = String(text.dropFirst(8).dropLast(9))
            }

            if let value {
                if line.hasPrefix("+") { added.insert(value) }
                if line.hasPrefix("-") { removed.insert(value) }
            }
            // The old and the new value both follow the unchanged key.
            if text.hasPrefix("<key>") {
                followsPlistKey = text.contains("CFBundleShortVersionString")
            } else if text.hasPrefix("@@") {
                followsPlistKey = false
            }
        }
        return (added, removed)
    }
    #endif
}
