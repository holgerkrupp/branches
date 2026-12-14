import Foundation

nonisolated public struct AppStoreCredentials: Codable, Equatable, Sendable {
    public var issuerID: String
    public var keyID: String
    /// Contents of the `.p8` file. Only ever stored in the Keychain.
    public var privateKey: String

    public init(issuerID: String, keyID: String, privateKey: String) {
        self.issuerID = issuerID
        self.keyID = keyID
        self.privateKey = privateKey
    }
}

nonisolated public struct AppStoreApp: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let bundleID: String
    /// Sales reports name an in-app purchase's app by this.
    public var sku: String?

    public init(id: String, name: String, bundleID: String, sku: String? = nil) {
        self.sku = sku
        self.id = id
        self.name = name
        self.bundleID = bundleID
    }
}

nonisolated public enum AppStorePlatform: String, Codable, CaseIterable, Sendable, Identifiable {
    case iOS = "IOS"
    case macOS = "MAC_OS"
    case tvOS = "TV_OS"
    case visionOS = "VISION_OS"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .iOS: return "iOS"
        case .macOS: return "macOS"
        case .tvOS: return "tvOS"
        case .visionOS: return "visionOS"
        }
    }
}

/// Link between one repository and one App Store app.
nonisolated public struct AppStoreMapping: Codable, Hashable, Sendable {
    public var appID: String
    public var appName: String
    /// Release tag name with `{version}` and optionally `{build}` placeholders.
    public var tagFormat: String
    /// `nil` tracks the repository's default branch.
    public var branch: String?

    public init(appID: String, appName: String, tagFormat: String = "v{version}", branch: String? = nil) {
        self.appID = appID
        self.appName = appName
        self.tagFormat = tagFormat
        self.branch = branch
    }

    public func tagName(version: String, build: String?) -> String {
        tagFormat.replacingOccurrences(of: "{version}", with: version)
            .replacingOccurrences(of: "{build}", with: build ?? "")
    }
}

nonisolated public struct AppStoreVersion: Codable, Hashable, Sendable {
    /// Opaque App Store Connect resource ID. Optional for backwards-compatible caches.
    public let id: String?
    public let versionString: String
    /// Raw `appVersionState`, for example `IN_REVIEW`.
    public let state: String
    public let createdDate: Date?
    public let buildNumber: String?
    public let uploadedDate: Date?

    public init(id: String? = nil, versionString: String, state: String, createdDate: Date? = nil, buildNumber: String? = nil, uploadedDate: Date? = nil) {
        self.id = id
        self.versionString = versionString
        self.state = state
        self.createdDate = createdDate
        self.buildNumber = buildNumber
        self.uploadedDate = uploadedDate
    }

    public var isLive: Bool { Self.isLive(state) }

    public static func isLive(_ state: String) -> Bool {
        state == "READY_FOR_DISTRIBUTION" || state == "READY_FOR_SALE"
    }
    /// Whether a version in this state is or once was on the App Store.
    public static func wasReleased(_ state: String) -> Bool {
        isLive(state) || ["REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE", "PREORDER_READY_FOR_SALE"].contains(state)
    }

    public var stateTitle: String { Self.title(for: state) }

    public static func title(for state: String) -> String {
        switch state {
        case "READY_FOR_DISTRIBUTION": return "Ready for Distribution"
        case "READY_FOR_SALE": return "Ready for Sale"
        case "PREPARE_FOR_SUBMISSION": return "Prepare for Submission"
        case "WAITING_FOR_REVIEW": return "Waiting for Review"
        case "IN_REVIEW": return "In Review"
        case "PENDING_DEVELOPER_RELEASE": return "Pending Developer Release"
        default: return state.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
        }
    }
}

nonisolated public struct AppStoreVersionLocalization: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let locale: String
    public let description: String?
    public let keywords: String?
    public let marketingURL: URL?
    public let promotionalText: String?
    public let supportURL: URL?
    public let whatsNew: String?

    public init(id: String, locale: String, description: String? = nil, keywords: String? = nil, marketingURL: URL? = nil, promotionalText: String? = nil, supportURL: URL? = nil, whatsNew: String? = nil) {
        self.id = id
        self.locale = locale
        self.description = description
        self.keywords = keywords
        self.marketingURL = marketingURL
        self.promotionalText = promotionalText
        self.supportURL = supportURL
        self.whatsNew = whatsNew
    }
}

nonisolated public enum AppStoreMetadataField: String, CaseIterable, Sendable {
    case description, keywords, marketingURL, promotionalText, supportURL, whatsNew

    public var characterLimit: Int? {
        switch self {
        case .description, .whatsNew: return 4_000
        case .promotionalText: return 170
        case .keywords: return 100 // Apple specifies bytes; validation is performed separately.
        case .marketingURL, .supportURL: return nil
        }
    }
}

nonisolated public enum AppStoreMetadataValidation {
    public static func error(for field: AppStoreMetadataField, value: String) -> String? {
        if field == .keywords {
            guard value.lengthOfBytes(using: .utf8) <= 100 else { return "Keywords must be 100 bytes or fewer." }
        } else if let limit = field.characterLimit, value.count > limit {
            return "(field.rawValue) must be (limit) characters or fewer."
        }
        return nil
    }
}

extension AppStoreVersionLocalization {
    nonisolated public func value(for field: AppStoreMetadataField) -> String? {
        switch field {
        case .description: description
        case .keywords: keywords
        case .marketingURL: marketingURL?.absoluteString
        case .promotionalText: promotionalText
        case .supportURL: supportURL?.absoluteString
        case .whatsNew: whatsNew
        }
    }
}

/// A TestFlight build.
nonisolated public struct AppStoreBuild: Codable, Hashable, Sendable {
    public let id: String?
    public let version: String?
    public let buildNumber: String
    public let uploadedDate: Date?
    public let processingState: String?

    public init(id: String? = nil, version: String?, buildNumber: String, uploadedDate: Date?, processingState: String? = nil) {
        self.id = id
        self.version = version
        self.buildNumber = buildNumber
        self.uploadedDate = uploadedDate
        self.processingState = processingState
    }
}

nonisolated public struct ReleaseCommitSelection: Equatable, Sendable {
    public let included: [UnshippedCommit]
    public let omittedCount: Int
    public let omittedReasons: [String]

    public init(included: [UnshippedCommit], omittedCount: Int, omittedReasons: [String]) {
        self.included = included
        self.omittedCount = omittedCount
        self.omittedReasons = omittedReasons
    }
}

nonisolated public enum ReleaseCommitFilter {
    public static func select(_ commits: [UnshippedCommit], budget: Int = 6_000) -> ReleaseCommitSelection {
        let excluded = commits.filter { isMerge($0.message) || isMaintenance($0.message) }
        let candidates = commits.filter { !isMerge($0.message) && !isMaintenance($0.message) }
        var used = 0
        var included: [UnshippedCommit] = []
        for commit in candidates {
            let cost = commit.message.count + 8
            guard used + cost <= budget || included.isEmpty else { break }
            included.append(commit)
            used += cost
        }
        return ReleaseCommitSelection(included: included, omittedCount: commits.count - included.count,
                                      omittedReasons: [excluded.isEmpty ? nil : "merge, version bump, test, or maintenance commits", included.count < candidates.count ? "context budget" : nil].compactMap { $0 })
    }

    private static func isMerge(_ message: String) -> Bool { message.lowercased().hasPrefix("merge ") }
    private static func isMaintenance(_ message: String) -> Bool {
        let value = message.lowercased()
        return value.range(of: #"\b(version|build)\s*(bump|number|to)\b|\b(chore|test|tests|maintenance|ci|deps?)\b"#, options: .regularExpression) != nil
    }
}

nonisolated public struct ScreenshotCandidate: Equatable, Sendable {
    public let fileName: String
    public let displayType: String
    public let width: Int
    public let height: Int

    public init(fileName: String, displayType: String, width: Int, height: Int) {
        self.fileName = fileName
        self.displayType = displayType
        self.width = width
        self.height = height
    }
}

nonisolated public struct ReleaseReadiness: Equatable, Sendable {
    public let metadata: [String]
    public let screenshots: [String]
    public let build: [String]
    public let submission: [String]

    public init(metadata: [String] = [], screenshots: [String] = [], build: [String] = [], submission: [String] = []) {
        self.metadata = metadata; self.screenshots = screenshots; self.build = build; self.submission = submission
    }

    public var isReady: Bool { metadata.isEmpty && screenshots.isEmpty && build.isEmpty && submission.isEmpty }

    public static func evaluate(version: AppStoreVersion, localizations: [AppStoreVersionLocalization], build: AppStoreBuild?, screenshotCount: Int) -> ReleaseReadiness {
        var metadata: [String] = []
        if localizations.isEmpty { metadata.append("At least one localization is required.") }
        if !version.isLive && localizations.contains(where: { $0.whatsNew?.isEmpty != false }) && version.state != "PREPARE_FOR_SUBMISSION" {
            metadata.append("What's New is required for an app update.")
        }
        let screenshots = screenshotCount == 0 ? ["At least one screenshot is required."] : []
        let buildIssues: [String]
        if let build, build.processingState == "VALID" || build.processingState == nil { buildIssues = [] }
        else { buildIssues = ["A processed build must be associated."] }
        let submission = version.state == "PREPARE_FOR_SUBMISSION" || version.state == "READY_FOR_REVIEW" ? [] : ["The version is not in a submittable state."]
        return ReleaseReadiness(metadata: metadata, screenshots: screenshots, build: buildIssues, submission: submission)
    }
}

nonisolated public struct ReleaseDraft: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let appID: String
    public let platform: AppStorePlatform
    public let versionID: String
    public let locale: String
    public var text: String
    public let sourceCommitIDs: [String]
    public let omittedCommitCount: Int
    public let createdAt: Date

    public init(appID: String, platform: AppStorePlatform, versionID: String, locale: String, text: String = "", sourceCommitIDs: [String] = [], omittedCommitCount: Int = 0, createdAt: Date = Date()) {
        self.appID = appID; self.platform = platform; self.versionID = versionID; self.locale = locale; self.text = text
        self.sourceCommitIDs = sourceCommitIDs; self.omittedCommitCount = omittedCommitCount; self.createdAt = createdAt
        id = [appID, platform.rawValue, versionID, locale].joined(separator: ":")
    }
}

nonisolated public struct ReleaseDraftStore: Sendable {
    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func load(_ id: String) -> ReleaseDraft? {
        guard let data = try? Data(contentsOf: file(id)), let draft = try? JSONDecoder().decode(ReleaseDraft.self, from: data) else { return nil }
        return draft
    }

    public func save(_ draft: ReleaseDraft) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: file(draft.id), options: .atomic)
    }

    public func remove(_ id: String) { try? FileManager.default.removeItem(at: file(id)) }

    private func file(_ id: String) -> URL { directory.appendingPathComponent(Data(id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_") + ".json") }
}

nonisolated public enum ScreenshotValidation {
    public static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg"]

    public static func error(for candidate: ScreenshotCandidate) -> String? {
        let ext = candidate.fileName.split(separator: ".").last.map(String.init)?.lowercased()
        guard let ext, supportedExtensions.contains(ext) else { return "Screenshots must be PNG, JPG, or JPEG files." }
        guard candidate.width > 0, candidate.height > 0 else { return "Screenshot dimensions must be positive." }
        return nil
    }
}

nonisolated public struct AppStoreTransition: Codable, Hashable, Sendable {
    public let versionString: String
    public let state: String
    /// When the change was first observed (on the first sync, the upload or creation date).
    public let date: Date

    public init(versionString: String, state: String, date: Date) {
        self.versionString = versionString
        self.state = state
        self.date = date
    }
}

/// Release state of an app on one platform.
nonisolated public struct AppStorePlatformStatus: Codable, Equatable, Sendable, Identifiable {
    public var platform: AppStorePlatform
    /// The most recently created version.
    public var current: AppStoreVersion?
    /// The version customers can download.
    public var live: AppStoreVersion?
    public var latestBuild: AppStoreBuild?
    /// The newest submissions. Missing in caches written by earlier versions.
    public var recent: [AppStoreVersion]?
    /// Oldest first.
    public var history: [AppStoreTransition]

    public var id: AppStorePlatform { platform }

    public init(platform: AppStorePlatform, current: AppStoreVersion? = nil, live: AppStoreVersion? = nil, latestBuild: AppStoreBuild? = nil, recent: [AppStoreVersion]? = nil, history: [AppStoreTransition] = []) {
        self.platform = platform
        self.current = current
        self.live = live
        self.latestBuild = latestBuild
        self.recent = recent
        self.history = history
    }

    public var statusChangedDate: Date? {
        history.last { $0.versionString == current?.versionString && $0.state == current?.state }?.date
    }

    /// When the live version became available. The API has no release date, so this is
    /// the day the app was first seen live, else the build's upload date.
    public var releaseDate: Date? {
        guard let live else { return nil }
        return history.first { $0.versionString == live.versionString && AppStoreVersion.isLive($0.state) }?.date
            ?? live.uploadedDate ?? live.createdDate
    }

    /// The newest TestFlight build when it is not the one attached to the current version.
    public var newerBuild: AppStoreBuild? {
        guard let latestBuild else { return nil }
        if latestBuild.buildNumber == current?.buildNumber, latestBuild.version == current?.versionString { return nil }
        if let attached = current?.uploadedDate, let uploaded = latestBuild.uploadedDate, uploaded <= attached { return nil }
        return latestBuild
    }
}

nonisolated public struct ReleaseTagSuggestion: Equatable, Sendable {
    public let tag: String
    public let detail: String
}

/// Everything cached about a linked app.
nonisolated public struct AppStoreStatus: Codable, Equatable, Sendable {
    public var appID: String
    public var fetchedAt: Date
    /// One entry for each platform the app has, in a fixed order.
    public var platforms: [AppStorePlatformStatus]

    public init(appID: String, fetchedAt: Date, platforms: [AppStorePlatformStatus]) {
        self.appID = appID
        self.fetchedAt = fetchedAt
        self.platforms = platforms
    }

    public subscript(platform: AppStorePlatform) -> AppStorePlatformStatus? {
        platforms.first { $0.platform == platform }
    }

    /// Tag names for the recent submissions, newest first.
    public func tagSuggestions(for mapping: AppStoreMapping) -> [ReleaseTagSuggestion] {
        let submissions = platforms.flatMap { status in
            (status.recent ?? [status.current, status.live].compactMap { $0 }).map { (status.platform, $0) }
        }
        .sorted { ($0.1.createdDate ?? .distantPast) > ($1.1.createdDate ?? .distantPast) }

        var tags: [String] = []
        var details: [String: [String]] = [:]
        for (platform, version) in submissions {
            let tag = mapping.tagName(version: version.versionString, build: version.buildNumber)
            let detail = "\(platform.title) \(version.versionString) · \(version.stateTitle)"
            if details[tag] == nil { tags.append(tag) }
            if details[tag]?.contains(detail) != true { details[tag, default: []].append(detail) }
        }
        return tags.map { ReleaseTagSuggestion(tag: $0, detail: details[$0, default: []].joined(separator: ", ")) }
    }

    private enum CodingKeys: String, CodingKey {
        case appID, fetchedAt, platforms
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appID = try values.decode(String.self, forKey: .appID)
        fetchedAt = try values.decode(Date.self, forKey: .fetchedAt)
        if let platforms = try values.decodeIfPresent([AppStorePlatformStatus].self, forKey: .platforms) {
            self.platforms = platforms
        } else {
            // Caches written for a single chosen platform keep their observed history.
            platforms = [try AppStorePlatformStatus(from: decoder)]
        }
    }
}
