import Foundation

/// Refreshes the status of linked apps and records observed state transitions.
nonisolated public struct ReleaseSynchronizer: Sendable {
    public struct Result: Sendable {
        public var statuses: [String: AppStoreStatus] = [:]
        /// Repositories whose status changed since the previous sync.
        public var changed: [String] = []
        public var errors: [String: String] = [:]
    }

    private let client: AppStoreConnectClient

    public init(client: AppStoreConnectClient) {
        self.client = client
    }

    /// Requests are made only for the given mappings: no links, no network traffic.
    @concurrent
    public func synchronize(
        _ mappings: [String: AppStoreMapping],
        previous: [String: AppStoreStatus],
        now: Date = Date()
    ) async -> Result {
        var result = Result()
        for (key, mapping) in mappings.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { break }
            do {
                let versions = try await client.versions(appID: mapping.appID, platform: mapping.platform)
                let build = try await client.latestBuild(appID: mapping.appID, platform: mapping.platform)
                // History belongs to one app and platform; relinking starts over.
                let old = previous[key].flatMap { $0.appID == mapping.appID && $0.platform == mapping.platform ? $0 : nil }
                let status = Self.status(mapping: mapping, versions: versions, build: build, previous: old, now: now)
                if let old, status.history.count > old.history.count { result.changed.append(key) }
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
        mapping: AppStoreMapping,
        versions: [AppStoreVersion],
        build: AppStoreBuild?,
        previous: AppStoreStatus?,
        now: Date
    ) -> AppStoreStatus {
        let current = versions.first
        var history = previous?.history ?? []
        if let current {
            let last = history.last { $0.versionString == current.versionString }
            if last?.state != current.state {
                // Without an earlier observation the change date is unknown, so use the
                // closest date App Store Connect provides.
                let date = previous == nil ? current.uploadedDate ?? current.createdDate ?? now : now
                history.append(AppStoreTransition(versionString: current.versionString, state: current.state, date: date))
            }
        }
        return AppStoreStatus(
            appID: mapping.appID,
            platform: mapping.platform,
            fetchedAt: now,
            current: current,
            live: versions.first(where: \.isLive),
            latestBuild: build,
            history: Array(history.suffix(100))
        )
    }
}
