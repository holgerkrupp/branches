import SwiftUI

/// Commits that are not part of the live release yet.
struct UnshippedSections<Row: View>: View {
    let releases: ReleaseStore
    let repository: Repository
    @ViewBuilder let commitRow: (_ id: String, _ message: String, _ detail: String) -> Row

    /// Platforms that shipped the same release share one section.
    private var unshippedGroups: [(platforms: [AppStorePlatform], state: UnshippedState)] {
        let states = releases.unshippedStates(for: repository)
        var groups: [(platforms: [AppStorePlatform], state: UnshippedState)] = []
        for platform in AppStorePlatform.allCases {
            guard let state = states[platform] else { continue }
            if let index = groups.firstIndex(where: { $0.state == state }) {
                groups[index].platforms.append(platform)
            } else {
                groups.append(([platform], state))
            }
        }
        return groups
    }

    @Environment(SubscriptionManager.self) private var subscriptionManager

    private var isLocked: Bool {
        releases.mapping(for: repository).map { subscriptionManager.isAppLocked($0.appID, linked: releases.linkedApps) } ?? false
    }

    var body: some View {
        if !isLocked {
            sections
        }
    }

    private var sections: some View {
        ForEach(unshippedGroups, id: \.platforms) { group in
            section(group.state, platforms: group.platforms.map(\.title).joined(separator: ", "))
        }
    }

    @ViewBuilder
    private func section(_ state: UnshippedState, platforms: String) -> some View {
        switch state {
        case let .commits(unshipped):
            let since = unshipped.source == .tag ? unshipped.base : String(unshipped.base.prefix(7))
            Section("\(platforms): Unshipped Commits (\(unshipped.count)) — \(since) to \(unshipped.branch)") {
                if unshipped.source != .tag {
                    Text(unshipped.source == .commitMessage
                         ? "No release tag. Counted from the commit whose message names \(unshipped.version)."
                         : "No release tag. Counted from the commit that set the project version to \(unshipped.version).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let web = repository.originWebURL, unshipped.count > 0 {
                    Link("Compare on the Web", destination: RepositoryWebLinks.compare(from: unshipped.base, to: unshipped.branch, base: web))
                }
                ForEach(unshipped.commits) { commit in
                    commitRow(commit.id, commit.message, "\(commit.author) · \(commit.date)")
                }
                if unshipped.count > unshipped.commits.count {
                    Text("\(unshipped.count - unshipped.commits.count) older commits not shown").foregroundStyle(.secondary)
                }
                if unshipped.count == 0 {
                    Text("Everything on \(unshipped.branch) has shipped.").foregroundStyle(.secondary)
                }
            }
        case let .releaseNotFound(tag, version):
            Section("\(platforms): Unshipped Commits") {
                Text("No tag “\(tag)”, and no recent commit message or project change names version \(version). Tag the released commit, fetch tags, or change the tag format.")
                    .foregroundStyle(.secondary)
            }
        case let .branchNotFound(branch):
            Section("\(platforms): Unshipped Commits") {
                Text("Branch “\(branch)” was not found.").foregroundStyle(.secondary)
            }
        case .noLiveRelease:
            Section("\(platforms): Unshipped Commits") {
                Text("No version is live on the App Store yet.").foregroundStyle(.secondary)
            }
        }
    }
}
