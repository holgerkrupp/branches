import Foundation

/// Refreshes the status of linked apps and records observed state transitions.
nonisolated public struct ReleaseSynchronizer: Sendable {
    public struct Change: Sendable, Equatable {
        public let key: String
        public let platform: AppStorePlatform
    }

    public struct Result: Sendable {
        public var statuses: [String: AppStoreStatus] = [:]
        /// Platforms whose status changed since the previous sync.
        public var changed: [Change] = []
        public var errors: [String: String] = [:]
    }

    private let client: AppStoreConnectClient

    public init(client: AppStoreConnectClient) {
        self.client = client
    }

    /// Requests are made only for the given mappings: no links, no network traffic.
    ///
    /// `previous` must stay `consuming`: callers pass stored state that may be replaced
    /// while a request is pending. Borrowed, optimized builds passed it without a retain
    /// and crashed reading the freed dictionary.
    @concurrent
    public func synchronize(
        _ mappings: [String: AppStoreMapping],
        previous: consuming [String: AppStoreStatus],
        now: Date = Date()
    ) async -> Result {
        var result = Result()
        for (key, mapping) in mappings.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { break }
            do {
                let versions = try await client.versions(appID: mapping.appID)
                let builds = try await client.latestBuilds(appID: mapping.appID, expected: Set(versions.keys))
                // History belongs to one app; relinking starts over.
                let old = previous[key].flatMap { $0.appID == mapping.appID ? $0 : nil }
                let status = Self.status(appID: mapping.appID, versions: versions, builds: builds, previous: old, now: now)
                for platform in status.platforms {
                    if let earlier = old?[platform.platform], platform.history.count > earlier.history.count {
                        result.changed.append(Change(key: key, platform: platform.platform))
                    }
                }
                result.statuses[key] = status
            } catch is CancellationError {
                break
            } catch {
                result.errors[key] = error.localizedDescription
            }
        }
        return result
    }

    public static func status(
        appID: String,
        versions: [AppStorePlatform: [AppStoreVersion]],
        builds: [AppStorePlatform: AppStoreBuild],
        previous: AppStoreStatus?,
        now: Date
    ) -> AppStoreStatus {
        let platforms = AppStorePlatform.allCases.compactMap { platform -> AppStorePlatformStatus? in
            let versions = versions[platform] ?? []
            let build = builds[platform]
            guard !versions.isEmpty || build != nil else { return nil }

            let current = versions.first
            let earlier = previous?[platform]
            var history = earlier?.history ?? []
            if let current {
                let last = history.last { $0.versionString == current.versionString }
                if last?.state != current.state {
                    // Without an earlier observation the change date is unknown, so use the
                    // closest date App Store Connect provides.
                    let date = earlier == nil ? current.uploadedDate ?? current.createdDate ?? now : now
                    history.append(AppStoreTransition(versionString: current.versionString, state: current.state, date: date))
                }
            }
            return AppStorePlatformStatus(
                platform: platform,
                current: current,
                live: versions.first(where: \.isLive),
                latestBuild: build,
                recent: Array(versions.prefix(5)),
                history: Array(history.suffix(100))
            )
        }
        return AppStoreStatus(appID: appID, fetchedAt: now, platforms: platforms)
    }
}
