import CoreData
import Foundation
import SwiftData
#if SWIFT_PACKAGE
import ReleaseServices
#endif

/// A repository that was added on one of the user's Macs.
nonisolated public struct LibraryEntry: Equatable, Sendable, Identifiable {
    public var key: String
    public var name: String
    /// Remote URL to browse, or the web address of a local clone.
    public var address: String?
    public var isRemote: Bool

    public var id: String { key }

    public init(key: String, name: String, address: String?, isRemote: Bool) {
        self.key = key
        self.name = name
        self.address = address
        self.isRemote = isRemote
    }
}

nonisolated public struct LibrarySnapshot: Equatable, Sendable {
    public var entries: [LibraryEntry] = []
    public var mappings: [String: AppStoreMapping] = [:]
    public var statuses: [String: AppStoreStatus] = [:]
    public var hidden: Set<String> = []
    public var groups: [RepositoryGroup] = []
    public var plans: [String: Plan] = [:]
    public var pinnedKeys: [String] = []
    public var focuses: [String: PortfolioFocus] = [:]
    public var channels: [String: [DistributionChannel]] = [:]
    public var hidesForks = false
    public var hidesArchived = false

    public var isEmpty: Bool { self == LibrarySnapshot() }
}

/// Identifies a repository on every Mac by its remote, so folder paths don't matter.
nonisolated public enum RepositoryKey {
    public static func make(webURL: URL?) -> String? {
        guard let webURL, let host = webURL.host()?.lowercased() else { return nil }
        var path = webURL.path.lowercased()
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        return path.isEmpty ? nil : "git:" + host + path
    }
}

/// The synced library. Secrets and security-scoped bookmarks are never stored here.
@MainActor
public final class LibraryDatabase {
    public static let schema = Schema([LibraryEntryRecord.self, PreferenceRecord.self, GroupRecord.self, FilterRecord.self, PlanRecord.self, SidebarPreferenceRecord.self, FocusRecord.self, DistributionRecord.self])

    private let container: ModelContainer
    private var observer: (any NSObjectProtocol)?

    private var context: ModelContext { container.mainContext }

    public init(configuration: ModelConfiguration) throws {
        container = try ModelContainer(for: Self.schema, configurations: configuration)
    }

    public static func inMemory() throws -> LibraryDatabase {
        try LibraryDatabase(configuration: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Calls back after changes from another Mac have arrived.
    public func observeImports(_ handler: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { notification in
            let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
            guard let event = notification.userInfo?[key] as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated { handler() }
        }
    }

    public func snapshot() -> LibrarySnapshot {
        var result = LibrarySnapshot()

        // Newest first, so the first record of each key wins.
        var seen = Set<String>()
        for record in fetch(LibraryEntryRecord.self).sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(record.key).inserted {
            result.entries.append(LibraryEntry(key: record.key, name: record.name, address: record.address, isRemote: record.isRemote))
        }
        result.entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        seen = []
        for record in fetch(PreferenceRecord.self).sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(record.key).inserted {
            result.mappings[record.key] = record.mappingData.flatMap { try? JSONDecoder().decode(AppStoreMapping.self, from: $0) }
            result.statuses[record.key] = record.statusData.flatMap { try? JSONDecoder().decode(AppStoreStatus.self, from: $0) }
            if record.isHidden { result.hidden.insert(record.key) }
        }

        seen = []
        let groups = fetch(GroupRecord.self).sorted { $0.updatedAt > $1.updatedAt }.filter { seen.insert($0.groupID).inserted }
        result.groups = groups.sorted { ($0.order, $0.name) < ($1.order, $1.name) }.compactMap { record in
            guard let id = UUID(uuidString: record.groupID) else { return nil }
            let members = record.membersData.flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
            return RepositoryGroup(id: id, name: record.name, members: members, isCollapsed: record.isCollapsed)
        }

        seen = []
        for record in fetch(PlanRecord.self).sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(record.key).inserted {
            result.plans[record.key] = record.planData.flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
        }

        seen = []
        for record in fetch(FocusRecord.self).sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(record.key).inserted {
            result.focuses[record.key] = record.focusData.flatMap { try? JSONDecoder().decode(PortfolioFocus.self, from: $0) } ?? PortfolioFocus()
        }

        seen = []
        for record in fetch(DistributionRecord.self).sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(record.key).inserted {
            result.channels[record.key] = record.channelsData.flatMap { try? JSONDecoder().decode([DistributionChannel].self, from: $0) }
        }

        if let filters = fetch(FilterRecord.self).max(by: { $0.updatedAt < $1.updatedAt }) {
            result.hidesForks = filters.hidesForks
            result.hidesArchived = filters.hidesArchived
        }
        if let record = fetch(SidebarPreferenceRecord.self).max(by: { $0.updatedAt < $1.updatedAt }) {
            result.pinnedKeys = record.pinnedKeysData.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        }
        return result
    }

    // MARK: - Changes

    public func setEntry(_ entry: LibraryEntry) {
        let record = single(entries(entry.key)) { LibraryEntryRecord(key: entry.key) }
        record.name = entry.name
        record.address = entry.address
        record.isRemote = entry.isRemote
        record.updatedAt = Date()
        save()
    }

    public func removeEntry(_ key: String) {
        entries(key).forEach(context.delete)
        save()
    }

    public func setMapping(_ mapping: AppStoreMapping?, for key: String) {
        let record = preference(key)
        record.mappingData = mapping.flatMap { try? JSONEncoder().encode($0) }
        if mapping == nil { record.statusData = nil }
        record.updatedAt = Date()
        save()
    }

    /// Written only when something observable changed, not on every refresh.
    public func setStatus(_ status: AppStoreStatus, for key: String) {
        let record = preference(key)
        if let data = record.statusData, let old = try? JSONDecoder().decode(AppStoreStatus.self, from: data),
           old.appID == status.appID, old.platforms == status.platforms {
            return
        }
        record.statusData = try? JSONEncoder().encode(status)
        record.updatedAt = Date()
        save()
    }

    public func setHidden(_ hidden: Bool, for key: String) {
        let existing = preferences(key)
        guard hidden || existing.contains(where: \.isHidden) else { return }
        let record = preference(key)
        record.isHidden = hidden
        record.updatedAt = Date()
        save()
    }

    /// Writes changed groups and deletes only those named in `removed`, so a group that
    /// just arrived from another Mac survives.
    public func setGroups(_ groups: [RepositoryGroup], removed: Set<UUID> = []) {
        let records = fetch(GroupRecord.self)
        for (order, group) in groups.enumerated() {
            let matches = records.filter { $0.groupID == group.id.uuidString }
            let record = single(matches) { GroupRecord(groupID: group.id.uuidString) }
            let members = (try? JSONEncoder().encode(group.members.sorted())) ?? Data()
            guard record.name != group.name || record.order != order
                    || record.isCollapsed != group.isCollapsed || record.membersData != members else { continue }
            record.name = group.name
            record.order = order
            record.isCollapsed = group.isCollapsed
            record.membersData = members
            record.updatedAt = Date()
        }
        for record in records where removed.contains(where: { $0.uuidString == record.groupID }) {
            context.delete(record)
        }
        save()
    }

    /// An emptied plan keeps its record, so that the removal syncs too.
    public func setPlan(_ plan: Plan, for key: String) {
        let existing = fetch(PlanRecord.self).filter { $0.key == key }
        guard !plan.isEmpty || !existing.isEmpty else { return }
        let record = single(existing) { PlanRecord(key: key) }
        record.planData = plan.isEmpty ? nil : try? JSONEncoder().encode(plan)
        record.updatedAt = Date()
        save()
    }

    /// Without channels the record stays, so that the removal syncs too.
    public func setChannels(_ channels: [DistributionChannel], for key: String) {
        let existing = fetch(DistributionRecord.self).filter { $0.key == key }
        guard !channels.isEmpty || !existing.isEmpty else { return }
        let record = single(existing) { DistributionRecord(key: key) }
        record.channelsData = channels.isEmpty ? nil : try? JSONEncoder().encode(channels)
        record.updatedAt = Date()
        save()
    }

    public func setFilters(hidesForks: Bool, hidesArchived: Bool) {
        let record = single(fetch(FilterRecord.self)) { FilterRecord() }
        record.hidesForks = hidesForks
        record.hidesArchived = hidesArchived
        record.updatedAt = Date()
        save()
    }

    public func setPinnedKeys(_ keys: [String]) {
        let record = single(fetch(SidebarPreferenceRecord.self)) { SidebarPreferenceRecord() }
        let data = try? JSONEncoder().encode(keys)
        guard record.pinnedKeysData != data else { return }
        record.pinnedKeysData = data
        record.updatedAt = Date()
        save()
    }

    public func setFocus(_ focus: PortfolioFocus, for key: String) {
        let record = single(fetch(FocusRecord.self).filter { $0.key == key }) { FocusRecord(key: key) }
        record.focusData = try? JSONEncoder().encode(focus)
        record.updatedAt = Date()
        save()
    }

    /// Moves everything stored under a folder path to the repository's portable key.
    public func rekey(_ old: String, to new: String) {
        for record in entries(old) {
            if entries(new).isEmpty { record.key = new } else { context.delete(record) }
        }
        for record in preferences(old) {
            if preferences(new).isEmpty { record.key = new } else { context.delete(record) }
        }
        let plans = fetch(PlanRecord.self)
        for record in plans where record.key == old {
            if plans.contains(where: { $0.key == new }) { context.delete(record) } else { record.key = new }
        }
        let focuses = fetch(FocusRecord.self)
        for record in focuses where record.key == old {
            if focuses.contains(where: { $0.key == new }) { context.delete(record) } else { record.key = new }
        }
        let distributions = fetch(DistributionRecord.self)
        for record in distributions where record.key == old {
            if distributions.contains(where: { $0.key == new }) { context.delete(record) } else { record.key = new }
        }
        var groups = snapshot().groups
        for index in groups.indices where groups[index].members.remove(old) != nil {
            groups[index].members.insert(new)
        }
        setGroups(groups)
    }

    // MARK: - Records

    private func entries(_ key: String) -> [LibraryEntryRecord] {
        fetch(LibraryEntryRecord.self).filter { $0.key == key }
    }

    private func preferences(_ key: String) -> [PreferenceRecord] {
        fetch(PreferenceRecord.self).filter { $0.key == key }
    }

    private func preference(_ key: String) -> PreferenceRecord {
        single(preferences(key)) { PreferenceRecord(key: key) }
    }

    /// The newest of the matching records, creating one if needed and dropping duplicates.
    private func single<Record: PersistentModel & Timestamped>(_ matches: [Record], create: () -> Record) -> Record {
        let sorted = matches.sorted { $0.updatedAt > $1.updatedAt }
        sorted.dropFirst().forEach(context.delete)
        if let first = sorted.first { return first }
        let record = create()
        context.insert(record)
        return record
    }

    private func fetch<Record: PersistentModel>(_ type: Record.Type) -> [Record] {
        (try? context.fetch(FetchDescriptor<Record>())) ?? []
    }

    private func save() {
        try? context.save()
    }
}

nonisolated protocol Timestamped {
    var updatedAt: Date { get }
}

extension LibraryEntryRecord: Timestamped {}
extension PreferenceRecord: Timestamped {}
extension GroupRecord: Timestamped {}
extension FilterRecord: Timestamped {}
extension PlanRecord: Timestamped {}
extension SidebarPreferenceRecord: Timestamped {}
extension FocusRecord: Timestamped {}
extension DistributionRecord: Timestamped {}
