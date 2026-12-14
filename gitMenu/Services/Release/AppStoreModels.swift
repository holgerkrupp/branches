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
    public let sku: String?
    public let bundleID: String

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
    public var sku: String?
    public var skuIssuer: String?
    public var appID: String
    public var appName: String
    public var platform: AppStorePlatform
    /// Release tag name with `{version}` and optionally `{build}` placeholders.
    public var tagFormat: String
    /// `nil` tracks the repository's default branch.
    public var branch: String?

    public init(appID: String, appName: String, platform: AppStorePlatform, tagFormat: String = "v{version}", branch: String? = nil) {
        self.appID = appID
        self.appName = appName
        self.platform = platform
        self.tagFormat = tagFormat
        self.branch = branch
    }

    public func tagName(version: String, build: String?) -> String {
        tagFormat.replacingOccurrences(of: "{version}", with: version)
            .replacingOccurrences(of: "{build}", with: build ?? "")
    }
}

nonisolated public struct AppStoreVersion: Codable, Hashable, Sendable {
    public let versionString: String
    /// Raw `appVersionState`, for example `IN_REVIEW`.
    public let state: String
    public let createdDate: Date?
    public let buildNumber: String?
    public let uploadedDate: Date?

    public init(versionString: String, state: String, createdDate: Date? = nil, buildNumber: String? = nil, uploadedDate: Date? = nil) {
        self.versionString = versionString
        self.state = state
        self.createdDate = createdDate
        self.buildNumber = buildNumber
        self.uploadedDate = uploadedDate
    }

    public var isLive: Bool { state == "READY_FOR_DISTRIBUTION" || state == "READY_FOR_SALE" }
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

/// A TestFlight build.
nonisolated public struct AppStoreBuild: Codable, Hashable, Sendable {
    public let version: String?
    public let buildNumber: String
    public let uploadedDate: Date?

    public init(version: String?, buildNumber: String, uploadedDate: Date?) {
        self.version = version
        self.buildNumber = buildNumber
        self.uploadedDate = uploadedDate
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

/// Everything cached about a linked app.
nonisolated public struct AppStoreStatus: Codable, Equatable, Sendable {
    public var sku: String?
    public var skuIssuer: String?
    public var appID: String
    public var platform: AppStorePlatform
    public var fetchedAt: Date
    /// The most recently created version.
    public var current: AppStoreVersion?
    /// The version customers can download.
    public var live: AppStoreVersion?
    public var latestBuild: AppStoreBuild?
    /// Oldest first.
    public var history: [AppStoreTransition]

    public init(appID: String, platform: AppStorePlatform, fetchedAt: Date, current: AppStoreVersion? = nil, live: AppStoreVersion? = nil, latestBuild: AppStoreBuild? = nil, history: [AppStoreTransition] = []) {
        self.appID = appID
        self.platform = platform
        self.fetchedAt = fetchedAt
        self.current = current
        self.live = live
        self.latestBuild = latestBuild
        self.history = history
    }

    public var statusChangedDate: Date? {
        history.last { $0.versionString == current?.versionString && $0.state == current?.state }?.date
    }

    /// The newest TestFlight build when it is not the one attached to the current version.
    public var newerBuild: AppStoreBuild? {
        guard let latestBuild else { return nil }
        if latestBuild.buildNumber == current?.buildNumber, latestBuild.version == current?.versionString { return nil }
        if let attached = current?.uploadedDate, let uploaded = latestBuild.uploadedDate, uploaded <= attached { return nil }
        return latestBuild
    }
}
