import Foundation
import SwiftData

nonisolated public enum PortfolioFocusCategory: String, Codable, CaseIterable, Sendable {
    case focusNow, next, maintain, sideProject, paused, unclassified
    public var displayName: String {
        switch self { case .focusNow: "Focus now"; case .next: "Next"; case .maintain: "Maintain"; case .sideProject: "Side project"; case .paused: "Paused"; case .unclassified: "Unclassified" }
    }
}

nonisolated public struct PortfolioFocus: Codable, Equatable, Sendable {
    public var category: PortfolioFocusCategory
    public var rank: Int?
    public var goal: String
    public var reviewDate: Date?
    public init(category: PortfolioFocusCategory = .unclassified, rank: Int? = nil, goal: String = "", reviewDate: Date? = nil) {
        self.category = category; self.rank = rank; self.goal = goal; self.reviewDate = reviewDate
    }
}

// CloudKit requires every attribute to be optional or to have a default value, and does
// not support unique constraints; duplicates are merged when reading and writing.

@Model
nonisolated final class LibraryEntryRecord {
    var key: String = ""
    var name: String = ""
    var address: String?
    var isRemote: Bool = false
    var updatedAt: Date = Date.distantPast

    init(key: String) { self.key = key }
}

@Model
nonisolated final class FocusRecord {
    var key: String = ""
    var focusData: Data?
    var updatedAt: Date = Date.distantPast
    init(key: String) { self.key = key }
}

@Model
nonisolated final class SidebarPreferenceRecord {
    var pinnedKeysData: Data?
    var updatedAt: Date = Date.distantPast

    init() {}
}

@Model
nonisolated final class PreferenceRecord {
    var key: String = ""
    var mappingData: Data?
    var statusData: Data?
    var isHidden: Bool = false
    var updatedAt: Date = Date.distantPast

    init(key: String) { self.key = key }
}

@Model
nonisolated final class GroupRecord {
    var groupID: String = ""
    var name: String = ""
    var order: Int = 0
    var isCollapsed: Bool = false
    var membersData: Data?
    var updatedAt: Date = Date.distantPast

    init(groupID: String) { self.groupID = groupID }
}

@Model
nonisolated final class FilterRecord {
    var hidesForks: Bool = false
    var hidesArchived: Bool = false
    var updatedAt: Date = Date.distantPast

    init() {}
}

@Model
nonisolated final class DistributionRecord {
    var key: String = ""
    /// The encoded channels; `nil` once all have been removed.
    var channelsData: Data?
    var updatedAt: Date = Date.distantPast

    init(key: String) { self.key = key }
}

@Model
nonisolated final class PlanRecord {
    var key: String = ""
    /// The encoded `Plan`; `nil` once it has been emptied.
    var planData: Data?
    var updatedAt: Date = Date.distantPast

    init(key: String) { self.key = key }
}
