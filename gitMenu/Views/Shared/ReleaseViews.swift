import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case repositories = "Repositories"
    case apps = "Apps"

    var id: String { rawValue }
}

enum SidebarFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unshipped = "Unshipped"
    case linked = "Linked"

    var id: String { rawValue }
}

enum RepositorySort: String, CaseIterable, Identifiable {
    case name = "Name"
    case releaseDate = "Release Date"

    var id: String { rawValue }
}

extension AppStoreVersion {
    var symbolName: String {
        if isLive { return "checkmark.circle.fill" }
        if state.contains("REJECTED") || state == "INVALID_BINARY" { return "xmark.octagon.fill" }
        if state.contains("REVIEW") { return "clock.fill" }
        return "pencil.circle.fill"
    }

    var tint: Color {
        if isLive { return .green }
        if state.contains("REJECTED") || state == "INVALID_BINARY" { return .red }
        if state.contains("REVIEW") { return .orange }
        return .secondary
    }
}

/// Side by side where there is room, stacked on a phone.
struct AdaptiveStack<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

/// One line of release state for each platform of a linked repository.
struct ReleaseStatusLines: View {
    let releases: ReleaseStore
    let repository: Repository

    var body: some View {
        ForEach(releases.status(for: repository)?.platforms ?? []) { platform in
            if let version = platform.current {
                HStack(spacing: 4) {
                    Image(systemName: version.symbolName)
                        .foregroundStyle(version.tint)
                        .accessibilityHidden(true)
                    Text("\(platform.platform.title) \(version.versionString) · \(version.stateTitle)")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .lineLimit(1)
            }
        }
    }
}

/// Unshipped commit count of a linked repository; empty otherwise.
struct ReleaseBadge: View {
    let releases: ReleaseStore
    let repository: Repository

    var body: some View {
        let count = releases.unshippedCount(for: repository)
        if count > 0 {
            let detail = AppStorePlatform.allCases.compactMap { platform in
                releases.unshippedStates(for: repository)[platform]?.count.map { "\(platform.title): \($0)" }
            }.joined(separator: ", ")
            Text("↑\(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 5)
                .background(Color.orange.opacity(0.2), in: Capsule())
                .help("Unshipped commits — \(detail)")
                .accessibilityLabel("Unshipped commits, \(detail)")
        }
    }
}
