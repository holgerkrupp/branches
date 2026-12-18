import Charts
import SwiftUI

// Cards, tiles and bars shared by the portfolio overview and the overview of one app.

/// A titled content card. With an action, the title opens the details behind the card.
struct OverviewCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let action: (() -> Void)?
    private let content: Content

    init(_ title: LocalizedStringKey, action: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.action = action
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "chevron.forward").imageScale(.small).accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .touchTarget()
                .accessibilityAddTraits(.isHeader)
            } else {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(.overviewCard, in: .rect(cornerRadius: 12))
    }
}

extension ShapeStyle where Self == Color {
    static var overviewCard: Color {
        #if os(macOS)
        Color.primary.opacity(0.05)
        #else
        Color(.secondarySystemGroupedBackground)
        #endif
    }
}

/// Cards side by side where each gets a readable width, else one below the other.
struct OverviewRow<Content: View>: View {
    var minimumWidth: CGFloat = 280
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                Group(subviews: content) { cards in
                    ForEach(cards) { card in
                        card.frame(minWidth: minimumWidth, idealWidth: minimumWidth, maxWidth: .infinity)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) { content }
        }
    }
}

/// One headline number that opens its details.
struct OverviewMetricTile: View {
    let title: LocalizedStringKey
    /// `nil` when the number is not known, which must not look like zero.
    let value: String?
    let detail: String
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Text(value ?? "—")
                    .font(.title.bold())
                    .monospacedDigit()
                    .foregroundStyle(value == nil ? Color.secondary : tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(value ?? String(localized: "Not available"))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(.overviewCard, in: .rect(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// One ranked horizontal bar, optionally stacked.
struct OverviewBar: Identifiable {
    struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    let id: String
    let name: String
    let value: String
    let segments: [Segment]
    var accessibilityValue: String?
}

/// Bars on a common scale. A row opens what it stands for.
struct OverviewBars: View {
    let bars: [OverviewBar]
    let open: (OverviewBar) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let maximum = max(bars.map { $0.segments.reduce(0) { $0 + max(0, $1.value) } }.max() ?? 0, 1)
        VStack(spacing: 4) {
            ForEach(bars) { bar in
                Button { open(bar) } label: {
                    Group {
                        if typeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(bar.name)
                                chart(bar, maximum: maximum)
                                Text(bar.value).monospacedDigit().foregroundStyle(.secondary)
                            }
                        } else {
                            HStack(spacing: 10) {
                                Text(bar.name).lineLimit(1).frame(width: 110, alignment: .leading)
                                chart(bar, maximum: maximum)
                                Text(bar.value)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(minWidth: 36, alignment: .trailing)
                            }
                        }
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .touchTarget()
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(bar.name)
                .accessibilityValue(bar.accessibilityValue ?? bar.value)
            }
        }
    }

    private func chart(_ bar: OverviewBar, maximum: Double) -> some View {
        Chart(bar.segments) { segment in
            BarMark(x: .value("Value", max(0, segment.value)), y: .value("Row", bar.id), height: .fixed(8))
                .foregroundStyle(segment.color)
        }
        .chartXScale(domain: 0...maximum)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(maxWidth: .infinity, minHeight: 8, maxHeight: 8)
        .background(Color.primary.opacity(0.06))
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

// MARK: - Backlog

extension WorkPriority {
    /// The priorities the backlog bars show. "Not now" stays out.
    static let backlog: [WorkPriority] = [.must, .should, .nice, .untriaged]

    var backlogColor: Color {
        switch self {
        case .must: return .red
        case .should: return .orange
        case .nice: return .blue
        case .untriaged, .notNow: return .gray
        }
    }

    var backlogSymbol: String {
        switch self {
        case .must: return "exclamationmark.circle.fill"
        case .should: return "arrow.up.circle.fill"
        case .nice: return "circle.fill"
        case .untriaged, .notNow: return "questionmark.circle.fill"
        }
    }
}

struct PriorityLegend: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private var items: some View {
        ForEach(WorkPriority.backlog, id: \.self) { priority in
            HStack(spacing: 4) {
                Image(systemName: priority.backlogSymbol).foregroundStyle(priority.backlogColor)
                Text(priority.title)
            }
        }
    }
}

/// The open work of one app or repository, by priority.
struct AppBacklogCard: View {
    let releases: ReleaseStore
    let item: SidebarItem
    let open: (RepositoryDetailMode) -> Void

    @State private var failed = false

    private var remote: RemoteRef? {
        item.repository.flatMap(releases.remoteRef).flatMap { releases.login(for: $0.host) == nil ? nil : $0 }
    }

    var body: some View {
        let source = releases.workNextSource(for: [item])
        let entries = source.entries.filter { $0.triage.priority != .notNow }
        let destination: RepositoryDetailMode = remote == nil ? .plan : .issues
        let isCut = remote.map { !releases.isIssueListComplete($0, open: true) } ?? false
        OverviewCard("Backlog", action: { open(destination) }) {
            if source.isComplete || !entries.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entries.count.formatted() + (isCut || !source.isComplete ? "+" : ""))
                        .font(.title.bold())
                        .monospacedDigit()
                    Text("open items").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            OverviewBars(bars: WorkPriority.backlog.compactMap { priority in
                let matching = entries.filter { $0.triage.priority == priority }
                guard !matching.isEmpty else { return nil }
                return OverviewBar(
                    id: priority.rawValue, name: priority.title, value: matching.count.formatted(),
                    segments: [.init(id: priority.rawValue, value: Double(matching.count), color: priority.backlogColor)]
                )
            }) { _ in open(destination) }
            if failed {
                note("Issues could not be loaded.")
            } else if !source.isComplete {
                note("Issues are not loaded yet.")
            } else if isCut {
                note("Only the first issues are loaded, so the counts are incomplete.")
            } else if entries.isEmpty {
                Text("No open issues or plan tasks.").foregroundStyle(.secondary)
            }
            if remote == nil, item.repository != nil {
                note("Plan tasks only. Sign in to the Git account to include issues.")
            }
        }
        .task(id: remote?.id) {
            guard let remote, releases.issueList(remote, open: true) == nil else { return }
            do {
                try await releases.loadIssues(remote, open: true)
                failed = false
            } catch {
                failed = !Task.isCancelled
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Release track

/// Live, the version on its way, TestFlight and the working copy of one platform.
struct ReleaseTrackCard: View {
    let releases: ReleaseStore
    let repository: Repository?
    let status: AppStorePlatformStatus
    let fetchedAt: Date
    let open: () -> Void

    var body: some View {
        OverviewCard("\(status.platform.title) release track", action: open) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) { cells(minimumWidth: 140) }
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) { cells(minimumWidth: nil) }
            }
            if Date.now.timeIntervalSince(fetchedAt) > 86_400 {
                Label("Last updated \(fetchedAt.formatted(.relative(presentation: .named)))", systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func cells(minimumWidth: CGFloat?) -> some View {
        cell(
            label: String(localized: "Live"), symbol: "checkmark.circle.fill", tint: status.live == nil ? .gray : .green,
            value: status.live?.versionString ?? String(localized: "Not live"),
            detail: status.live == nil ? nil : String(localized: "in the App Store"),
            minimumWidth: minimumWidth
        )
        if let current = status.current, !current.isLive {
            cell(
                label: currentLabel(current), symbol: current.symbolName, tint: current.tint,
                value: current.versionString,
                detail: current.buildNumber.map { String(localized: "build \($0)") },
                minimumWidth: minimumWidth
            )
        } else {
            cell(
                label: String(localized: "Next version"), symbol: "circle.dashed", tint: .gray,
                value: String(localized: "None"), detail: nil, minimumWidth: minimumWidth
            )
        }
        cell(
            label: "TestFlight", symbol: "airplane.circle.fill", tint: status.latestBuild == nil ? .gray : .blue,
            value: status.latestBuild.map { $0.version ?? $0.buildNumber } ?? String(localized: "No build"),
            detail: status.latestBuild.map { build in
                [String(localized: "build \(build.buildNumber)"), build.uploadedDate?.formatted(.dateTime.day().month())]
                    .compactMap { $0 }.joined(separator: " · ")
            },
            minimumWidth: minimumWidth
        )
        if let repository {
            workingCopy(repository, minimumWidth: minimumWidth)
        }
    }

    private func currentLabel(_ version: AppStoreVersion) -> String {
        guard ReleaseStage(state: version.state) == .waiting, let since = status.statusChangedDate,
              let days = Calendar.current.dateComponents([.day], from: since, to: .now).day, days > 0 else { return version.stateTitle }
        let waited = Duration.seconds(days * 86_400).formatted(.units(allowed: [.days], width: .wide))
        return "\(version.stateTitle) · \(waited)"
    }

    private func workingCopy(_ repository: Repository, minimumWidth: CGFloat?) -> some View {
        let unshipped = releases.unshippedStates(for: repository)[status.platform]?.count
        let commits = unshipped.map { String(AttributedString(localized: "^[\($0) unshipped commit](inflect: true)").characters) }
        let value: String
        let detail: String?
        if repository.source.isRemote {
            value = commits ?? String(localized: "Not checked")
            detail = nil
        } else if let changes = repository.workingTreeStatus?.changeCount, changes > 0 {
            value = String(AttributedString(localized: "^[\(changes) change](inflect: true)").characters)
            detail = commits ?? String(localized: "uncommitted")
        } else {
            value = String(localized: "Clean")
            detail = commits ?? repository.currentBranchName
        }
        return cell(
            label: repository.source.isRemote ? String(localized: "Repository") : String(localized: "Working copy"),
            symbol: "laptopcomputer", tint: .gray, value: value, detail: detail, minimumWidth: minimumWidth
        )
    }

    private func cell(label: String, symbol: String, tint: Color, value: String, detail: String?, minimumWidth: CGFloat?) -> some View {
        let color = tint == .secondary ? Color.gray : tint
        return VStack(alignment: .leading, spacing: 3) {
            Label {
                Text(label)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .font(.caption)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: minimumWidth, idealWidth: minimumWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .background(color.opacity(0.1), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Downloads and rating

/// Daily downloads of the last 30 days; lifetime figures and updates are secondary.
struct DownloadsCard: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    @State private var showsHistory = false
    @State private var showsSetup = false

    private var insights: InsightsStore { releases.insights }

    var body: some View {
        let hasVendor = !insights.vendorNumber.isEmpty
        OverviewCard("Downloads, last 30 days", action: { if hasVendor { showsHistory = true } else { showsSetup = true } }) {
            if hasVendor {
                figures
            } else {
                Text("Add your vendor number to see downloads and proceeds.").foregroundStyle(.secondary)
                Button("Set Up Sales Reports", systemImage: "chart.bar") { showsSetup = true }
                    .buttonStyle(.bordered)
            }
        }
        .task(id: insights.vendorNumber) {
            await insights.loadSales(SalesRange.month.buckets())
            await releases.loadLifetimeSales()
        }
        .sheet(isPresented: $showsHistory) {
            PerformanceHistoryView(releases: releases, app: app)
        }
        .sheet(isPresented: $showsSetup) {
            OverviewSheet(title: "Sales Reports") {
                Form { PerformanceSection(releases: releases, app: app) }
                    .formStyle(.grouped)
            }
        }
    }

    @ViewBuilder
    private var figures: some View {
        let buckets = SalesRange.month.buckets()
        // Days without a report are left out instead of drawn as zero.
        let loaded = buckets.filter(insights.hasReports)
        let days = loaded.map { (date: $0.start, summary: SalesSummary(insights.rows($0), appID: app.id, sku: app.sku)) }
        let month = SalesSummary(days.flatMap(\.summary.rows))
        let lifetime = releases.lifetimeSales(of: [app])[app.id] ?? SalesSummary([])
        let lifetimeComplete = SalesRange.lifetimeBuckets().allSatisfy(insights.hasReports)

        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(loaded.isEmpty ? "—" : count(month.units(.download)))
                .font(.largeTitle.bold())
                .monospacedDigit()
                .accessibilityLabel(loaded.isEmpty ? String(localized: "Not available") : count(month.units(.download)))
            VStack(alignment: .leading, spacing: 1) {
                if lifetimeComplete {
                    Text("\(count(lifetime.units(.download))) lifetime")
                } else {
                    Text("At least \(count(lifetime.units(.download))) lifetime")
                }
                if !loaded.isEmpty {
                    Text("\(count(month.units(.update))) updates")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if !month.proceeds.isEmpty || !lifetime.proceeds.isEmpty {
            HStack(alignment: .top, spacing: 24) {
                if !loaded.isEmpty {
                    MoneyTile(title: String(localized: "Proceeds, 30 days"), amounts: month.proceeds, releases: releases)
                }
                MoneyTile(title: String(localized: "Proceeds, lifetime"), amounts: lifetime.proceeds, releases: releases)
            }
        }

        if !days.isEmpty, let first = buckets.first?.start, let last = buckets.last?.start {
            Chart(days, id: \.date) { day in
                BarMark(x: .value("Date", day.date, unit: .day), y: .value("Downloads", day.summary.units(.download)))
                    .cornerRadius(2)
                    .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(count(day.summary.units(.download)))
            }
            .chartXScale(domain: first...last.addingTimeInterval(86_400))
            .chartYAxis(.hidden)
            .frame(minHeight: 110, idealHeight: 130, maxHeight: .infinity)
            .accessibilityLabel("Downloads per day")
        }

        if let error = insights.salesError {
            Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
        }
        if loaded.count < buckets.count {
            HStack(spacing: 6) {
                if insights.isLoadingSales { ProgressView().controlSize(.small) }
                Text("Incomplete: reports for \(loaded.count) of \(buckets.count) days are loaded.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func count(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}

struct RatingCard: View {
    let releases: ReleaseStore
    let appID: String
    let open: () -> Void

    var body: some View {
        let insights = releases.insights
        let unanswered = insights.reviews[appID]?.filter { $0.response == nil }.count ?? 0
        OverviewCard("Rating", action: open) {
            if let rating = insights.ratings[appID] {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(rating.average.formatted(.number.precision(.fractionLength(1))))
                            .font(.largeTitle.bold())
                            .monospacedDigit()
                        StarsView(rating: Int(rating.average.rounded()))
                    }
                    Text("^[\(rating.count) rating](inflect: true)")
                    Text("\(Locale.current.localizedString(forRegionCode: rating.country.uppercased()) ?? rating.country) store")
                        .foregroundStyle(.secondary)
                    ProgressView(value: min(max(rating.average, 0), 5), total: 5)
                        .tint(.orange)
                        .accessibilityHidden(true)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            } else {
                Text(insights.reviews[appID] == nil && insights.reviewErrors[appID] == nil ? "Loading rating…" : "No rating available.")
                    .foregroundStyle(.secondary)
            }
            Button(unanswered == 0 ? String(localized: "Show Reviews") : String(localized: "Show Reviews (\(unanswered) unanswered)"), systemImage: "star.bubble", action: open)
                .buttonStyle(.bordered)
        }
        .task(id: appID) { await insights.loadReviews(appID) }
    }
}

/// A sheet with a title and a Done button.
struct OverviewSheet<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.defaultAction)
                    }
                }
        }
        #if os(macOS)
        .frame(width: 560, height: 560)
        #endif
    }
}

// MARK: - One app

/// The top of the overview of one app or repository: release track, downloads, rating,
/// backlog and what to work on next.
struct AppOverviewCards: View {
    let releases: ReleaseStore
    let item: SidebarItem
    /// The linked or shown App Store app; `nil` for a repository without one.
    let appID: String?
    let open: (RepositoryDetailMode) -> Void
    let showReviews: () -> Void

    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var details: AppStorePlatform?

    var body: some View {
        VStack(spacing: 12) {
            if let appID, !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps) {
                let status = releases.appStatus(appID, repository: item.repository)
                if let status, !status.platforms.isEmpty {
                    ForEach(status.platforms) { platform in
                        ReleaseTrackCard(releases: releases, repository: item.repository, status: platform, fetchedAt: status.fetchedAt) {
                            details = platform.platform
                        }
                    }
                } else {
                    OverviewCard("Release track") {
                        Text(emptyTrack(status)).foregroundStyle(.secondary)
                    }
                }
                if let error = releases.errors[item.repository?.stableKey ?? appID] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if releases.hasAppStoreCredentials {
                    if let app = releases.apps.first(where: { $0.id == appID }), app.sku != nil {
                        OverviewRow(minimumWidth: 260) {
                            DownloadsCard(releases: releases, app: app)
                            RatingCard(releases: releases, appID: appID, open: showReviews)
                        }
                        .id(appID)
                    } else {
                        // The app list carries the SKU that sales reports refer to.
                        OverviewCard("Downloads, last 30 days") {
                            Text("Loading app details…").foregroundStyle(.secondary)
                        }
                        .task(id: appID) { try? await releases.loadApps() }
                    }
                } else {
                    OverviewCard("Downloads, last 30 days") {
                        Text("Not connected. Add an App Store Connect key in Settings to see downloads and ratings.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let appID, releases.hasAppStoreCredentials, !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps) {
                OverviewCard("Store Assets", action: { open(.assets) }) {
                    Label("Screenshots, header and search images, templates and what is waiting for review.", systemImage: "photo.on.rectangle.angled")
                        .foregroundStyle(.secondary)
                }
            }
            if let repository = item.repository {
                DistributionCard(releases: releases, repository: repository, appID: appID)
            }
            OverviewRow(minimumWidth: 260) {
                AppBacklogCard(releases: releases, item: item, open: open)
                WorkNextCard(releases: releases, items: [item]) { _, mode in open(mode) }
            }
        }
        .sheet(item: $details) { platform in
            OverviewSheet(title: "Release Details") {
                Form {
                    if let appID, let status = releases.appStatus(appID, repository: item.repository)?[platform] {
                        Section(platform.title) {
                            AppStorePlatformDetails(status: status)
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
    }

    private func emptyTrack(_ status: AppStoreStatus?) -> LocalizedStringKey {
        if status != nil { return "No App Store versions or TestFlight builds yet." }
        if !releases.hasAppStoreCredentials { return "Not connected. Add an App Store Connect key in Settings to see the release state." }
        return "Release state not loaded yet."
    }
}
