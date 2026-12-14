#if os(macOS)
import AppIntents

struct BranchesRepositoryEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Repository"
    static var defaultQuery = BranchesRepositoryQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BranchesRepositoryQuery: EntityStringQuery {
    @Dependency private var store: GitMenuStore

    @MainActor
    private func available() -> [BranchesRepositoryEntity] {
        store.integrationRepositories.compactMap { repository in
            guard let route = store.integrationRoute(for: repository, kind: .repository) else { return nil }
            return BranchesRepositoryEntity(id: route.url.absoluteString, name: repository.name)
        }
    }

    @MainActor func suggestedEntities() async throws -> [BranchesRepositoryEntity] { available() }

    @MainActor func entities(for identifiers: [String]) async throws -> [BranchesRepositoryEntity] {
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
        guard let url = URL(string: repository.id), let route = BranchesRoute(url: url), let target = store.resolve(route) else {
            return .result(dialog: "Unshipped commit count is unavailable.")
        }
        let count = store.releases.unshippedCount(for: target)
        return .result(dialog: "\(count) unshipped commits.")
    }
}

struct GetBranchesReleaseStatus: AppIntent {
    static var title: LocalizedStringResource = "Get Release Status"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Repository") var repository: BranchesRepositoryEntity
    @Dependency private var store: GitMenuStore

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let url = URL(string: repository.id), let route = BranchesRoute(url: url), let target = store.resolve(route),
              let current = store.releases.status(for: target)?.platforms.compactMap(\.current).first else {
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
