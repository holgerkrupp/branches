#if os(macOS)
import Foundation

/// The add, browse and clone flows shared by the popover and the main window.
@MainActor
struct RepositoryActions {
    let store: GitMenuStore
    let subscriptionManager: SubscriptionManager

    private var startingDirectory: URL? {
        guard let repository = store.selectedRepository, !repository.source.isRemote else { return nil }
        return repository.url
    }

    func open() {
        guard !store.isImportingRepository,
              let url = RepositoryOpenPanel.chooseRepository(startingAt: startingDirectory) else { return }
        store.addRepository(from: url)
    }

    func clone() {
        guard !store.isImportingRepository,
              let remoteURL = RemoteRepositoryPrompt.requestURL(mode: .clone),
              let destination = RepositoryOpenPanel.chooseCloneDestination(
                startingAt: startingDirectory?.deletingLastPathComponent()
              ) else { return }
        store.cloneRepository(from: remoteURL, into: destination)
    }

    func browseRemote() {
        guard subscriptionManager.canAddRepository(nil, existing: store.hostedKeys) else {
            subscriptionManager.presentPaywall(.repositories, onUnlock: browseRemote)
            return
        }
        guard !store.isImportingRepository,
              let remoteURL = RemoteRepositoryPrompt.requestURL(mode: .browse) else { return }
        store.addRemoteRepository(from: remoteURL)
    }
}
#endif
