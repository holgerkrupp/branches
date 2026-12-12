import Foundation

/// What can be used without a subscription: one hosted repository and one App Store
/// app link. Folders on the Mac are not counted.
nonisolated public enum FreePlan {
    /// The first version that is free to download. Earlier ones were paid for once.
    public static let firstFreeVersion = "2026.2"

    /// Whether the first download was a paid one. `originalVersion` is the marketing
    /// version on the Mac; on iOS it is a build number, and iOS was never sold, so only
    /// Mac downloads count. Test environments report made-up versions.
    public static func boughtOneTimeVersion(originalVersion: String, boughtOnMac: Bool, isProduction: Bool) -> Bool {
        guard isProduction, boughtOnMac else { return false }
        return compareVersions(originalVersion, firstFreeVersion) == .orderedAscending
    }

    /// Version comparison for marketing versions. Unlike lexical comparison this
    /// treats 2026.10 as newer than 2026.2 and rejects malformed acquisition data.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func components(_ value: String) -> [Int]? {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && Int($0) != nil }) else { return nil }
            return parts.map { Int($0)! }
        }
        guard let left = components(lhs), let right = components(rhs) else { return .orderedSame }
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// The one that is free: once chosen it never changes. Several without a choice,
    /// as after a subscription ends, are all locked until the user picks.
    public static func allowed(_ candidates: some Collection<String>, chosen: String?) -> String? {
        chosen ?? (candidates.count == 1 ? candidates.first : nil)
    }

    /// A `nil` key asks whether adding anything could be possible at all.
    public static func canAdd(_ key: String?, to existing: some Collection<String>, chosen: String?) -> Bool {
        if let chosen { return key.map { $0 == chosen } ?? !existing.contains(chosen) }
        return existing.isEmpty || key.map(existing.contains) == true
    }

    /// `linked` maps repository keys to app IDs. The free app may move to another
    /// repository, but no other app takes its place.
    public static func canLink(_ repositoryKey: String, appID: String?, linked: [String: String], chosen: String?) -> Bool {
        if let chosen, let appID, appID != chosen { return false }
        return linked.isEmpty || linked[repositoryKey] != nil
    }
}
