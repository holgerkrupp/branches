import AppKit
import SwiftUI

/// Git state of one repository plus, for linked ones, its App Store release.
struct OverviewView: View {
    @Bindable var store: GitMenuStore
    let repository: Repository

    @State private var isEditingMapping = false

    private var releases: ReleaseStore { store.releases }

    var body: some View {
        Form {
            if let mapping = releases.mapping(for: repository) {
                AppStorePanelView(store: store, repository: repository, mapping: mapping) {
                    isEditingMapping = true
                }
                unshippedSection
            }

            Section("Git") {
                LabeledContent("Current Branch", value: repository.currentBranchName ?? "Detached HEAD")
                if let status = repository.workingTreeStatus {
                    LabeledContent("Working Copy", value: status.summaryText)
                }
                LabeledContent("Branches") {
                    Text(repository.branches.map(\.name).joined(separator: ", "))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                if let web = repository.originWebURL {
                    LabeledContent("Remote") {
                        Link(web.absoluteString, destination: web)
                    }
                }
            }

            Section("Recent Commits") {
                ForEach(repository.commits.prefix(10)) { commit in
                    commitRow(id: commit.id, message: commit.message, detail: "\(commit.author) · \(commit.dateText)")
                }
                if repository.commits.isEmpty {
                    Text("No commits").foregroundStyle(.secondary)
                }
            }

            if releases.mapping(for: repository) == nil, releases.hasAppStoreCredentials {
                Section {
                    Button("Link App Store App…") { isEditingMapping = true }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isEditingMapping) {
            AppStoreMappingSheet(store: store, repository: repository)
        }
        .task(id: repository.id) {
            await releases.updateUnshipped([repository])
        }
    }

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

    private var unshippedSection: some View {
        ForEach(unshippedGroups, id: \.platforms) { group in
            unshippedSection(group.state, platforms: group.platforms.map(\.title).joined(separator: ", "))
        }
    }

    @ViewBuilder
    private func unshippedSection(_ state: UnshippedState, platforms: String) -> some View {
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
                    commitRow(id: commit.id, message: commit.message, detail: "\(commit.author) · \(commit.date)")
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

    private func commitRow(id: String, message: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(id.prefix(7))
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(message).lineLimit(2).textSelection(.enabled)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !repository.source.isRemote {
                Button("Add Tag to This Commit", systemImage: "tag") { store.promptForTag(on: id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Add a release tag to this commit")
            }
            if let web = repository.originWebURL {
                Link(destination: RepositoryWebLinks.commit(id, base: web)) {
                    Image(systemName: "arrow.up.forward.square")
                }
                .accessibilityLabel("Open commit on the web")
            }
        }
    }
}
