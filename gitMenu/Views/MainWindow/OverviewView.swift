#if os(macOS)
import AppKit
import SwiftUI

/// Git state of one repository plus, for linked ones, its App Store release.
struct OverviewView: View {
    @Bindable var store: GitMenuStore
    let repository: Repository

    @State private var isEditingMapping = false
    @State private var isEditingFocus = false

    private var releases: ReleaseStore { store.releases }

    var body: some View {
        SectionColumns {
            if let assistant = releases.assistantRepository(repository) {
                Section("Assistant") {
                    AssistantButton(releases: releases, repositories: [assistant], id: assistant.key)
                }
            }

            if let mapping = releases.mapping(for: repository) {
                AppStorePanelView(releases: releases, repository: repository, mapping: mapping, onEdit: {
                    isEditingMapping = true
                }, onShowReviews: { store.detailMode = .reviews })
                AppInsightsSections(releases: releases, appID: mapping.appID)
                UnshippedSections(releases: releases, repository: repository) { id, message, detail in
                    commitRow(id: id, message: message, detail: detail)
                }
            }

            WorkNextSection(releases: releases, repository: repository) { _, mode in store.detailMode = mode }

            Section("Portfolio") {
                LabeledContent("Focus", value: releases.focus(for: repository).category.displayName)
                Button("Edit Focus…", systemImage: "target") { isEditingFocus = true }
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
        .sheet(isPresented: $isEditingMapping) {
            AppStoreMappingSheet(releases: releases, repository: repository)
        }
        .sheet(isPresented: $isEditingFocus) { PortfolioFocusEditor(releases: releases, repository: repository) }
        .task(id: repository.id) {
            await releases.updateUnshipped([repository])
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
                    .touchTarget()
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
#endif
