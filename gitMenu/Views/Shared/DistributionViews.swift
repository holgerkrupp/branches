import SwiftUI

/// What one channel currently shows: its published version and the one on its way.
private struct ChannelSummary: Identifiable {
    let id: String
    var title: String
    let symbol: String
    var live: String?
    var next: String?
    var nextState: String?
    var url: URL?
    var error: String?

    var versions: String {
        var parts = [live.map { String(localized: "\($0) released") } ?? String(localized: "Not released")]
        if let next {
            parts.append(nextState.map { "\(next) \($0)" } ?? next)
        }
        return parts.joined(separator: " · ")
    }
}

extension ReleaseStore {
    fileprivate func summary(of channel: DistributionChannel, in repository: Repository) -> ChannelSummary {
        let ref = remoteRef(repository)
        var summary = ChannelSummary(id: channel.id.uuidString, title: channel.name, symbol: channel.kind.symbolName)
        if channel.kind == .gitReleases {
            if summary.title.isEmpty {
                summary.title = ref.map { String(localized: "\($0.host.title) Releases") } ?? channel.kind.title
            }
            let status = gitReleases(for: repository)
            summary.live = status?.liveVersion
            summary.next = status?.nextVersion
            summary.nextState = status?.nextVersion == nil ? nil
                : status?.nextIsDraft == true ? String(localized: "Draft") : String(localized: "Pre-release")
            summary.url = status?.liveURL ?? ref?.webURL.appending(path: ref?.host.kind == .gitlab ? "-/releases" : "releases")
            summary.error = gitReleaseErrors[repository.stableKey]
        } else {
            if summary.title.isEmpty { summary.title = channel.kind.title }
            summary.live = channel.liveVersion.isEmpty ? nil : channel.liveVersion
            summary.next = channel.nextVersion.isEmpty ? nil : channel.nextVersion
            summary.nextState = summary.next == nil ? nil : channel.nextState.title
            summary.url = channel.webURL
            if let package = channel.playPackage, googlePlayAccount != nil {
                // Until Google has answered once, the entered versions stay.
                if let status = playReleases(package: package) {
                    summary.live = status.liveVersion
                    summary.next = status.nextVersion
                    summary.nextState = status.nextStateTitle
                }
                summary.error = playErrors[package]
                summary.url = summary.url ?? URL(string: "https://play.google.com/store/apps/details?id=\(package)")
            }
        }
        return summary
    }
}

extension DistributionChannelKind {
    var symbolName: String {
        switch self {
        case .gitReleases: "tag"
        case .googlePlay: "play.rectangle"
        case .website: "globe"
        case .other: "shippingbox"
        }
    }
}

/// One line for each channel besides the App Store, for lists.
struct ChannelVersionLines: View {
    let releases: ReleaseStore
    let repository: Repository

    var body: some View {
        ForEach(releases.channels(for: repository)) { channel in
            let summary = releases.summary(of: channel, in: repository)
            HStack(spacing: 4) {
                Image(systemName: summary.symbol).accessibilityHidden(true)
                Text("\(summary.title) \(summary.versions)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

/// Every way an app is distributed, each with its own versions.
struct DistributionCard: View {
    let releases: ReleaseStore
    let repository: Repository
    let appID: String?

    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var isEditing = false

    var body: some View {
        let channels = releases.channels(for: repository)
        OverviewCard("Distribution") {
            if channels.isEmpty {
                Text("Add GitHub releases, Google Play, a website or another place this app is published.")
                    .foregroundStyle(.secondary)
            }
            ForEach(appStoreSummaries + channels.map { releases.summary(of: $0, in: repository) }) { summary in
                ChannelRow(summary: summary)
            }
            Button(
                channels.isEmpty ? "Add Distribution Channel…" : "Edit Channels…",
                systemImage: channels.isEmpty ? "plus" : "pencil"
            ) { isEditing = true }
                .buttonStyle(.bordered)
        }
        .task(id: [repository.stableKey, releases.googlePlayAccount ?? ""] + channels.map { $0.playPackage ?? $0.kind.rawValue }) {
            await releases.refreshChannels([repository])
        }
        .sheet(isPresented: $isEditing) {
            DistributionEditor(releases: releases, repository: repository)
        }
    }

    private var appStoreSummaries: [ChannelSummary] {
        guard let appID, !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps) else { return [] }
        return (releases.status(for: repository)?.platforms ?? []).map { platform in
            let next = platform.current.flatMap { $0.isLive ? nil : $0 }
            return ChannelSummary(
                id: platform.platform.rawValue,
                title: String(localized: "App Store (\(platform.platform.title))"),
                symbol: "apple.logo",
                live: platform.live?.versionString,
                next: next?.versionString,
                nextState: next?.stateTitle,
                url: URL(string: "https://appstoreconnect.apple.com/apps/\(appID)/distribution")
            )
        }
    }
}

private struct ChannelRow: View {
    let summary: ChannelSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: summary.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title).font(.callout.weight(.semibold))
                Text(summary.versions)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let error = summary.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if let url = summary.url {
                Link(destination: url) {
                    Label("Open \(summary.title)", systemImage: "arrow.up.forward.square")
                        .labelStyle(.iconOnly)
                }
                .touchTarget()
            }
        }
    }
}

/// Adds, changes and removes the channels of one repository. Nothing is kept until Save.
struct DistributionEditor: View {
    let releases: ReleaseStore
    let repository: Repository

    @Environment(\.dismiss) private var dismiss
    @State private var channels: [DistributionChannel]

    init(releases: ReleaseStore, repository: Repository) {
        self.releases = releases
        self.repository = repository
        _channels = State(initialValue: releases.channels(for: repository))
    }

    private var availableKinds: [DistributionChannelKind] {
        DistributionChannelKind.allCases.filter { kind in
            kind != .gitReleases
                || releases.remoteRef(repository) != nil && !channels.contains { $0.kind == .gitReleases }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach($channels) { $channel in
                    Section(channel.kind == .gitReleases ? gitTitle : channel.kind.title) {
                        TextField("Name", text: $channel.name, prompt: Text(channel.kind == .gitReleases ? gitTitle : channel.kind.title))
                        if channel.kind == .gitReleases {
                            Text("Versions are read from the repository's releases. A newer draft or pre-release is shown as the next version.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            TextField("Link", text: $channel.link, prompt: Text(verbatim: "https://"))
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                #endif
                            if channel.kind == .googlePlay {
                                LabeledContent("Package Name") {
                                    TextField("Package Name", text: Binding(
                                        get: { channel.packageName ?? "" },
                                        set: { channel.packageName = $0 }
                                    ), prompt: Text(verbatim: "com.example.app"))
                                    .labelsHidden()
                                    .multilineTextAlignment(.trailing)
                                    .autocorrectionDisabled()
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    #endif
                                }
                                Text(playHint(for: channel))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if channel.playPackage == nil || releases.googlePlayAccount == nil {
                            LabeledContent("Released Version") {
                                TextField("Released Version", text: $channel.liveVersion, prompt: Text(verbatim: "1.3"))
                                    .labelsHidden()
                                    .multilineTextAlignment(.trailing)
                            }
                            LabeledContent("Next Version") {
                                TextField("Next Version", text: $channel.nextVersion, prompt: Text(verbatim: "1.4"))
                                    .labelsHidden()
                                    .multilineTextAlignment(.trailing)
                            }
                            if !channel.nextVersion.isEmpty {
                                Picker("State of Next Version", selection: $channel.nextState) {
                                    ForEach(DistributionState.allCases) { Text($0.title).tag($0) }
                                }
                            }
                            }
                        }
                        Button("Remove Channel", systemImage: "trash", role: .destructive) {
                            let id = channel.id
                            channels.removeAll { $0.id == id }
                        }
                    }
                }
                Section {
                    Menu("Add Channel", systemImage: "plus") {
                        ForEach(availableKinds) { kind in
                            Button(kind == .gitReleases ? gitTitle : kind.title, systemImage: kind.symbolName) {
                                channels.append(DistributionChannel(kind: kind))
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Distribution")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        releases.setChannels(channels, for: repository)
                        let releases = releases, repository = repository
                        Task { await releases.refreshChannels([repository]) }
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 520)
        #endif
    }

    private func playHint(for channel: DistributionChannel) -> LocalizedStringKey {
        if releases.googlePlayAccount == nil { return "Connect Google Play in Settings to read the versions automatically. Until then, enter them here." }
        if channel.playPackage == nil { return "Enter the package name or a Play Store link to read the versions automatically." }
        return "Versions and review state are read from the production track on Google Play."
    }

    private var gitTitle: String {
        releases.remoteRef(repository).map { String(localized: "\($0.host.title) Releases") } ?? DistributionChannelKind.gitReleases.title
    }
}
