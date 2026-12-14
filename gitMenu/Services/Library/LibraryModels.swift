import Foundation
import SwiftData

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
nonisolated final class PlanRecord {
    var key: String = ""
    /// The encoded `Plan`; `nil` once it has been emptied.
    var planData: Data?
    var updatedAt: Date = Date.distantPast

    init(key: String) { self.key = key }
}
