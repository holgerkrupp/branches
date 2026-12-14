#if os(macOS)
import AppIntents

struct BranchesRepositoryEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Repository"
    static var defaultQuery = BranchesRepositoryQuery()
    let id: URL
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BranchesRepositoryQuery: EntityStringQuery {
    @Dependency private var store: GitMenuStore

    @MainActor
    private func available() -> [BranchesRepositoryEntity] {
        store.integrationRepositories.compactMap { repository in
            guard let route = store.integrationRoute(for: repository, kind: .repository) else { return nil }
            return BranchesRepositoryEntity(id: route.url, name: repository.name)
        }
    }

    @MainActor func suggestedEntities() async throws -> [BranchesRepositoryEntity] { available() }

    @MainActor func entities(for identifiers: [URL]) async throws -> [BranchesRepositoryEntity] {
        available().filter { identifiers.contains($0.id) }
    }

    @MainActor func entities(matching string: String) async throws -> [BranchesRepositoryEntity] {
        available().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }
}

struct GetUnshippedCount: AppIntent {
    static var title: LocalizedStringResource = "Get Unshipped Commit Count"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Repository") var repository: BranchesRepositoryEntity
    @Dependency private var store: GitMenuStore

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let route = BranchesRoute(url: repository.id), let target = store.resolve(route),
              let count = store.releases.unshippedState(for: target)?.count else {
            return .result(dialog: "Unshipped commit count is unavailable.")
        }
        return .result(dialog: "\(count) unshipped commits.")
    }
}

struct GetBranchesReleaseStatus: AppIntent {
    static var title: LocalizedStringResource = "Get Release Status"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Repository") var repository: BranchesRepositoryEntity
    @Dependency private var store: GitMenuStore

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let route = BranchesRoute(url: repository.id), let target = store.resolve(route),
              let current = store.releases.status(for: target)?.current else {
            return .result(dialog: "Release status is unavailable.")
        }
        return .result(dialog: "Last known release status: \(current.stateTitle).")
    }
}

struct BranchesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetUnshippedCount(), phrases: ["Count unshipped commits in \(.applicationName)"],
                    shortTitle: "Unshipped Commits", systemImageName: "arrow.up.circle")
        AppShortcut(intent: GetBranchesReleaseStatus(), phrases: ["Check release status in \(.applicationName)"],
                    shortTitle: "Release Status", systemImageName: "app.badge")
    }
}
#endif
