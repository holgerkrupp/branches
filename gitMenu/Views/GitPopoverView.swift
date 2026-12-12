#if os(macOS)
import SwiftUI
import AppKit
import ServiceManagement

struct GitPopoverView: View {
    let store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    var isExpandedLayout: Bool = false

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var launchAtStartupEnabled = LaunchAtStartup.isEnabled
    @State private var launchAtStartupErrorMessage: String?
    @State private var showsOnboarding = false

    var body: some View {
        VStack(spacing: 0) {
            RepositoryPickerBar(
                store: store,
                onOpenRepository: openRepository,
                onBrowseRemoteRepository: openRemoteRepository,
                onCloneRepository: cloneRepository
            )

            Divider()
                .overlay(Color.white.opacity(0.06))

            if let repository = store.selectedRepository, store.isLocked(repository) {
                LockedView(
                    reason: .repositories,
                    chooseTitle: subscriptionManager.freeRepositoryKey == nil ? "Keep This Repository Free" : nil
                ) {
                    subscriptionManager.claimRepository(repository.stableKey)
                }
                .padding(20)
                .frame(maxHeight: .infinity, alignment: .top)
            } else if let repository = store.selectedRepository {
                VStack(spacing: 0) {
                    toolbar(for: repository)
                    if store.loadingIDs.contains(repository.id) {
                        ProgressView("Fetching history…")
                            .controlSize(.small)
                            .padding(8)
                    }
                    GitGraphView(
                        repository: repository,
                        store: store,
                        subscriptionManager: subscriptionManager,
                        commits: store.visibleCommits,
                        workingTreeStatus: repository.workingTreeStatus
                    )
                }
            } else if store.isImportingRepository {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)

                    Text(store.importProgressText)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "externaldrive.badge.questionmark")
                        .font(.system(size: 28))

                    Text("No Repositories")
                        .font(.system(size: 18, weight: .semibold))

                    Text("Open a local repository or browse a remote Git URL to see commit history here.")
                        .font(.system(size: 13.5))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 260)

                    Button(action: openRepository) {
                        Label("Open Repository…", systemImage: "folder.badge.plus")
                            .font(.system(size: 13.5, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            footer
        }
        .padding(8)
        .background(
            CommandKeyMonitor {
                openRepository()
            }
        )
        .onAppear {
            launchAtStartupEnabled = LaunchAtStartup.isEnabled
            store.repositoryViewDidAppear()
            showsOnboarding = !AppPreferences.onboardingCompleted
        }
        .onDisappear {
            store.repositoryViewDidDisappear()
        }
        .alert("Couldn’t Complete Git Operation", isPresented: Binding(
            get: { store.importErrorMessage != nil },
            set: { if !$0 { store.clearImportError() } }
        )) {
            Button("OK", role: .cancel) {
                store.clearImportError()
            }
        } message: {
            Text(store.importErrorMessage ?? "Please choose a valid Git repository.")
        }
        .alert("Couldn’t Update Startup Setting", isPresented: Binding(
            get: { launchAtStartupErrorMessage != nil },
            set: { if !$0 { launchAtStartupErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                launchAtStartupErrorMessage = nil
            }
        } message: {
            Text(launchAtStartupErrorMessage ?? "macOS rejected the startup setting change.")
        }
        .sheet(isPresented: $subscriptionManager.isPaywallPresented) {
            SubscriptionPaywallView(subscriptionManager: subscriptionManager)
        }
        .environment(subscriptionManager)
        .linkReportAlert(store.releases)
        .claimsFreePlan(subscriptionManager, releases: store.releases, hosted: store.hostedKeys, isLoaded: store.hasLoadedAll && store.loadingIDs.isEmpty)
        .sheet(isPresented: $showsOnboarding) {
            BranchesOnboardingView(releases: store.releases, onFinished: { showsOnboarding = false }, onGitConnected: {
                await store.releases.refreshHosts(store.repositories)
            }, onAppStoreConnected: {
                await store.releases.synchronize(store.visibleRepositories)
            }, onOpenBranches: {
                openMainWindow()
            })
            .frame(minWidth: 620, minHeight: 520)
        }
    }

    @ViewBuilder
    private func toolbar(for repository: Repository) -> some View {
        HStack(spacing: 8) {
            Button {
                store.showArchitecture(at: nil)
                openMainWindow()
            } label: {
                Label("Architecture", systemImage: "square.3.layers.3d")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .help("Show the architecture diagram in the main window")

            Picker("Branch", selection: Binding(
                get: { store.selectedBranchName },
                set: { store.selectBranch($0) }
            )) {
                Text(GitMenuStore.allBranchesName).tag(GitMenuStore.allBranchesName)
                ForEach(store.selectedBranches) { branch in
                    Text(branch.name).tag(branch.name)
                }
            }
            .pickerStyle(.menu)
            
            .tint(GitLaneColor.main.color)
            .disabled(store.isImportingRepository)

            Spacer(minLength: 0)

            syncMenu(for: repository)
/*
            toolbarButton(systemName: "line.3.horizontal.decrease", action: {})
                .disabled(store.isImportingRepository)
            toolbarButton(systemName: "arrow.up.left.and.arrow.down.right", action: openExpandedWindow)
 */
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
    }

    private func syncMenu(for repository: Repository) -> some View {
        Menu {
            if !repository.source.isRemote {
                Button("Pull Current Branch", systemImage: "arrow.down.circle") {
                    store.pullSelectedRepository()
                }
                .disabled(!repository.hasRemote || repository.currentBranchName == nil)

                Button("Push Current Branch", systemImage: "arrow.up.circle") {
                    store.pushSelectedRepository()
                }
                .disabled(!repository.hasRemote || repository.currentBranchName == nil)

                Divider()
            }

            Button(
                repository.source.isRemote ? "Fetch Remote History" : "Refresh Repository",
                systemImage: "arrow.clockwise"
            ) {
                store.refreshSelectedRepository()
            }

            Divider()

            Button("Link All to App Store Apps", systemImage: "link") {
                store.linkAllApps()
            }
            .disabled(store.releases.isLinking)
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(store.isImportingRepository)
        .help("Pull, push, refresh, or link apps")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Toggle("Launch at Startup", isOn: Binding(
                get: { launchAtStartupEnabled },
                set: updateLaunchAtStartup
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .help("Open gitMenu automatically when you sign in")

            Spacer()

            if store.isImportingRepository {
                ProgressView()
                    .controlSize(.small)

                Text(store.importProgressText)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            } else {
                Circle()
                    .fill(Color.green.opacity(0.85))
                    .frame(width: 6, height: 6)

                Text(store.selectedRepository?.updatedText ?? "Updated just now")
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            }

            Spacer()
            Button("Open Window", systemImage: "macwindow") {
                store.detailMode = .overview
                openMainWindow()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .help("Open the main window")

            Button("Settings", systemImage: "gearshape") {
                openSettings()
                NSApp.activate()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings")

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }

    private var actions: RepositoryActions {
        RepositoryActions(store: store, subscriptionManager: subscriptionManager)
    }

    private func openMainWindow() {
        store.showsDashboard = false
        openWindow(id: "main")
        NSApp.activate()
    }

    private func openRepository() { actions.open() }

    private func cloneRepository() { actions.clone() }

    private func openRemoteRepository() { actions.browseRemote() }

    private func pullSelectedRepository() {
        guard !store.isImportingRepository else {
            return
        }

        store.pullSelectedRepository()
    }

    private func pushSelectedRepository() {
        guard !store.isImportingRepository else {
            return
        }

        store.pushSelectedRepository()
    }

    private func refreshSelectedRepository() {
        guard !store.isImportingRepository else {
            return
        }

        store.refreshSelectedRepository()
    }

    private func updateLaunchAtStartup(_ isEnabled: Bool) {
        do {
            let status = try LaunchAtStartup.setEnabled(isEnabled)
            launchAtStartupEnabled = LaunchAtStartup.isEnabled
            if isEnabled, status == .requiresApproval {
                launchAtStartupErrorMessage = "Approve gitMenu in System Settings > General > Login Items to launch it at startup."
            }
        } catch {
            launchAtStartupEnabled = LaunchAtStartup.isEnabled
            launchAtStartupErrorMessage = error.localizedDescription
        }
    }
}

#Preview {
    let subscriptionManager = SubscriptionManager()
    GitPopoverView(
        store: GitMenuStore(
            service: GitService.mock,
            subscriptionManager: subscriptionManager
        ),
        subscriptionManager: subscriptionManager
    )
        .frame(width: 500, height: 720)
}
#endif
