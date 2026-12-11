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
        isProduction && boughtOnMac && originalVersion.compare(firstFreeVersion, options: .numeric) == .orderedAscending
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
