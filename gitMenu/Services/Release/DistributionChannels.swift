import Foundation

/// A way an app reaches its users besides the App Store.
nonisolated public enum DistributionChannelKind: String, Codable, CaseIterable, Sendable, Identifiable {
    /// The releases of the repository on its Git server. Versions are fetched.
    case gitReleases
    case googlePlay
    case website
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gitReleases: return String(localized: "Releases")
        case .googlePlay: return String(localized: "Google Play")
        case .website: return String(localized: "Website")
        case .other: return String(localized: "Other")
        }
    }
}

/// Where the next version of a channel stands.
nonisolated public enum DistributionState: String, Codable, CaseIterable, Sendable, Identifiable {
    case inDevelopment, testing, waitingForReview, readyToRelease, rejected

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inDevelopment: return String(localized: "In Development")
        case .testing: return String(localized: "Testing")
        case .waitingForReview: return String(localized: "Waiting for Review")
        case .readyToRelease: return String(localized: "Ready to Release")
        case .rejected: return String(localized: "Rejected")
        }
    }
}

/// One distribution channel of a repository. The versions are entered by the user,
/// except for `gitReleases`, which are read from the server.
nonisolated public struct DistributionChannel: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: DistributionChannelKind
    /// Replaces the kind's title, for example "Direct download".
    public var name: String
    public var link: String
    public var liveVersion: String
    public var nextVersion: String
    public var nextState: DistributionState
    /// Android application ID. Optional, as channels saved earlier don't have it.
    public var packageName: String?

    public init(
        id: UUID = UUID(), kind: DistributionChannelKind, name: String = "", link: String = "",
        liveVersion: String = "", nextVersion: String = "", nextState: DistributionState = .inDevelopment
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.link = link
        self.liveVersion = liveVersion
        self.nextVersion = nextVersion
        self.nextState = nextState
    }

    /// The app to ask Google Play about: the entered ID, else the one in a store link.
    public var playPackage: String? {
        guard kind == .googlePlay else { return nil }
        var value = packageName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty, let url = webURL, url.host()?.lowercased() == "play.google.com" {
            value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
        }
        return GooglePlayClient.isPackageName(value) ? value : nil
    }

    /// The link if it is a web address; "https://" may be left out when typing.
    public var webURL: URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false else { return nil }
        return url
    }

    func trimmed() -> DistributionChannel {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.liveVersion = liveVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.nextVersion = nextVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.packageName = packageName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if copy.packageName?.isEmpty == true { copy.packageName = nil }
        return copy
    }
}

/// The published version and the one on its way, as read from a Git server.
nonisolated public struct GitReleaseStatus: Codable, Equatable, Sendable {
    public var liveVersion: String?
    public var liveURL: URL?
    public var nextVersion: String?
    public var nextIsDraft: Bool

    /// `releases` newest first, as the servers list them.
    public init(releases: [RemoteRelease]) {
        let liveIndex = releases.firstIndex { !$0.isDraft && !$0.isPrerelease }
        let live = liveIndex.map { releases[$0] }
        let liveVersion = live.map { Self.version(tag: $0.tag) }
        // Only what is newer than the published version is still on its way.
        let next = releases[..<(liveIndex ?? releases.endIndex)]
            .first { Self.version(tag: $0.tag) != liveVersion }
        self.liveVersion = liveVersion
        liveURL = live?.webURL
        nextVersion = next.map { Self.version(tag: $0.tag) }
        nextIsDraft = next?.isDraft ?? false
    }

    /// `v1.4` is version 1.4; other tags are shown as they are.
    static func version(tag: String) -> String {
        guard let first = tag.first, first == "v" || first == "V", tag.dropFirst().first?.isNumber == true else { return tag }
        return String(tag.dropFirst())
    }
}
