import SwiftUI

private struct WorkNextCandidate: Identifiable {
    let id: String
    let item: SidebarItem
    let title: String
    let detail: String
    let mode: RepositoryDetailMode
    let rank: Int
}

/// Everything across all apps and repositories, to see what to tackle next.
struct DashboardView: View {
    let releases: ReleaseStore
    /// The entries the plan includes, without hidden ones.
    let items: [SidebarItem]
    /// Shows one entry, at the view that has the details.
    let open: (SidebarItem, RepositoryDetailMode) -> Void

    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var isLoading = false
    @State private var failedIssueLists = 0

    private var insights: InsightsStore { releases.insights }
    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    /// One entry for each app, preferring the one with a repository.
    private var appItems: [SidebarItem] {
        var seen: Set<String> = []
        let linked = releases.linkedApps
        return items.filter { item in
            guard let app = item.app, !subscriptionManager.isAppLocked(app.id, linked: linked) else { return false }
            return seen.insert(app.id).inserted
        }
    }

    private var hostedItems: [(item: SidebarItem, remote: RemoteRef)] {
        items.compactMap { item in
            guard let repository = item.repository, let remote = releases.remoteRef(repository),
                  releases.login(for: remote.host) != nil else { return nil }
            return (item, remote)
        }
    }

    var body: some View {
        SectionColumns {
            if isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading reviews, issues and sales…").foregroundStyle(.secondary)
                    }
                }
            }
            assistant
            revenue
            attention
            workNext
            nextSteps
            reviews
            issues
            unshipped
            ratings
        }
        .navigationTitle("Dashboard")
        .toolbar {
            Button("Reload", systemImage: "arrow.clockwise") { Task { await CachingTransport.$asksServer.withValue(true) { await load(again: true) } } }
                .disabled(isLoading)
        }
        .task(id: "\(items.count) \(appItems.count)") { await load(again: false) }
    }

    private var assistant: some View {
        var seen: Set<String> = []
        let repositories = hostedItems.compactMap { $0.item.repository.flatMap(releases.assistantRepository) }
            .filter { seen.insert($0.key).inserted }
        return Section("Assistant") {
            AssistantButton(releases: releases, repositories: repositories, id: "dashboard")
            if repositories.isEmpty {
                Text("Sign in to your Git accounts in Settings to ask about your repositories.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Loading

    private func load(again: Bool) async {
        isLoading = true
        defer { isLoading = false }
        let apps = appItems.compactMap(\.app)
        let hosted = hostedItems

        // The last 30 days need daily reports, which the lifetime ones don't include.
        async let recent: Void = insights.loadSales(SalesRange.month.buckets())
        async let sales: Void = releases.loadLifetimeSales()

        var failed = 0
        for entry in hosted where again || releases.issueList(entry.remote, open: true) == nil {
            do { try await releases.loadIssues(entry.remote, open: true) } catch { failed += 1 }
            if Task.isCancelled { return }
        }
        failedIssueLists = failed

        if releases.hasAppStoreCredentials {
            for app in apps where again || insights.reviews[app.id] == nil {
                await insights.loadReviews(app.id)
                if Task.isCancelled { return }
            }
            // Apps without a repository only know their state once asked.
            for item in appItems where item.repository == nil {
                guard let app = item.app, again || releases.appStatus(app.id, repository: nil) == nil else { continue }
                await releases.loadStatus(ofApp: app)
                if Task.isCancelled { return }
            }
        }
        await sales
        await recent
    }

    // MARK: - Revenue

    @ViewBuilder
    private var revenue: some View {
        let apps = appItems.compactMap(\.app)
        if !apps.isEmpty, insights.vendorNumber.isEmpty {
            Section("Revenue (Proceeds)") {
                Text("Save your vendor number under Performance on any app to see revenue here.")
                    .foregroundStyle(.secondary)
            }
        } else if !apps.isEmpty {
            let lifetime = releases.lifetimeSales(of: apps)
            let recentRows = SalesRange.month.buckets().flatMap(insights.rows)
            let recent = apps.map { SalesSummary(recentRows, appID: $0.id, sku: $0.sku) }
            let earners = appItems.compactMap { item -> (item: SidebarItem, value: Double)? in
                guard let app = item.app, let summary = lifetime[app.id],
                      let value = releases.exchangeRates?.total(summary.proceeds, in: currency).total, value > 0 else { return nil }
                return (item, value)
            }
            .sorted { $0.value > $1.value }
            .prefix(5)

            Section("Revenue (Proceeds)") {
                HStack(alignment: .top) {
                    MoneyTile(title: "Lifetime", amounts: Self.sum(lifetime.values.map(\.proceeds)), releases: releases)
                    Spacer()
                    MoneyTile(title: "Last 30 Days", amounts: Self.sum(recent.map(\.proceeds)), releases: releases)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Downloads, 30 Days").font(.caption).foregroundStyle(.secondary)
                        Text(recent.reduce(0) { $0 + $1.units(.download) }.formatted(.number.precision(.fractionLength(0))))
                            .font(.title2.weight(.semibold))
                    }
                }
                ForEach(Array(earners), id: \.item.key) { earner in
                    link(earner.item, .overview) {
                        HStack {
                            Text(earner.item.name).lineLimit(1)
                            Spacer()
                            Text("≈ " + earner.value.formatted(.currency(code: currency)))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private static func sum(_ amounts: [[String: Double]]) -> [String: Double] {
        amounts.reduce(into: [:]) { result, next in
            result.merge(next, uniquingKeysWith: +)
        }
    }

    // MARK: - Versions

    private struct Version: Identifiable {
        let item: SidebarItem
        let platform: AppStorePlatform
        let version: AppStoreVersion
        var id: String { item.key + platform.rawValue }

        /// Rejections first, then what waits for the developer, then what waits for Apple.
        var priority: Int {
            if version.state.contains("REJECTED") || version.state == "INVALID_BINARY" { return 0 }
            if version.state == "PENDING_DEVELOPER_RELEASE" { return 1 }
            if version.state == "PREPARE_FOR_SUBMISSION" { return 3 }
            return 2
        }
    }

    @ViewBuilder
    private var attention: some View {
        let versions = appItems.flatMap { item -> [Version] in
            let status = item.repository.flatMap { releases.status(for: $0) }
                ?? item.app.flatMap { releases.appStatus($0.id, repository: nil) }
            return (status?.platforms ?? []).compactMap { platform in
                guard let current = platform.current, !current.isLive else { return nil }
                return Version(item: item, platform: platform.platform, version: current)
            }
        }
        .sorted { ($0.priority, $0.item.name) < ($1.priority, $1.item.name) }

        if !versions.isEmpty {
            Section("Versions in Progress") {
                ForEach(versions) { entry in
                    link(entry.item, .overview) {
                        HStack {
                            Image(systemName: entry.version.symbolName)
                                .foregroundStyle(entry.version.tint)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.item.name).lineLimit(1)
                                Text("\(entry.platform.title) \(entry.version.versionString) · \(entry.version.stateTitle)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Plans

    @ViewBuilder
    private var workNext: some View {
        let planCandidates = items.flatMap { item -> [WorkNextCandidate] in
            let plan = releases.plan(for: item.repository, appID: item.app?.id)
            let focus = item.repository.map(releases.focus(for:)) ?? PortfolioFocus()
            return plan.tasks.filter { !$0.isDone && $0.triage.priority != .notNow }
                .enumerated().compactMap { index, task in
                    let triage = task.triage
                    guard triage.priority == .must || triage.isQuickWin(state: .actionable) else { return nil }
                    let reason = triage.isQuickWin(state: .actionable) ? "High impact · small effort" : "Must do"
                    return WorkNextCandidate(id: "plan:\(item.key):\(task.id)", item: item, title: task.title, detail: "\(reason) · \(focus.category.displayName)", mode: .plan, rank: triage.isQuickWin(state: .actionable) ? 1 : index)
                }
        }
        let issueCandidates = hostedItems.flatMap { entry -> [WorkNextCandidate] in
            let focus = entry.item.repository.map(releases.focus(for:)) ?? PortfolioFocus()
            return (releases.issueList(entry.remote, open: true) ?? []).compactMap { issue in
                let triage = releases.triage(for: RemoteIssueTriageKey(repository: entry.item.repository?.stableKey ?? entry.remote.id, number: issue.number))
                guard triage.priority == .must || triage.isQuickWin(state: .actionable) else { return nil }
                let reason = triage.isQuickWin(state: .actionable) ? "High impact · small effort" : "Must do"
                return WorkNextCandidate(id: "issue:\(entry.remote.id):\(issue.number)", item: entry.item, title: issue.title, detail: "\(reason) · \(focus.category.displayName)", mode: .issues, rank: triage.isQuickWin(state: .actionable) ? 1 : 0)
            }
        }
        let candidates = Array((planCandidates + issueCandidates).sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }.prefix(3))

        Section("Work Next") {
            if candidates.isEmpty {
                Text("Triage work in Issues or Plan to build this shortlist.").foregroundStyle(.secondary)
            }
            ForEach(candidates) { candidate in
                link(candidate.item, candidate.mode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(candidate.title).lineLimit(2)
                        Text("\(candidate.item.name) · \(candidate.detail)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !candidates.isEmpty {
                Text("Ranked from local priority and estimates; blocked or incomplete sources are not treated as ready.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var nextSteps: some View {
        let planned = items.compactMap { item -> (item: SidebarItem, tasks: [PlanTask], open: Int)? in
            let plan = releases.plan(for: item.repository, appID: item.app?.id)
            let tasks = plan.tasks.filter { !$0.isDone }
            return tasks.isEmpty ? nil : (item, Array(tasks.prefix(3)), tasks.count)
        }

        Section("Next Steps") {
            if planned.isEmpty {
                Text("No open tasks. Add them under Plan on an app or repository.").foregroundStyle(.secondary)
            }
            ForEach(planned, id: \.item.key) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    link(entry.item, .plan) {
                        HStack {
                            Text(entry.item.name).fontWeight(.semibold).lineLimit(1)
                            Spacer()
                            Text("\(entry.open) open").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(entry.tasks) { task in
                        HStack(alignment: .firstTextBaseline) {
                            Button {
                                complete(task, of: entry.item)
                            } label: {
                                Label("Complete", systemImage: "circle").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .touchTarget()
                            Text(task.title)
                        }
                    }
                }
            }
        }
    }

    private func complete(_ task: PlanTask, of item: SidebarItem) {
        var plan = releases.plan(for: item.repository, appID: item.app?.id)
        guard let index = plan.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        plan.tasks[index].isDone = true
        releases.setPlan(plan, for: item.repository, appID: item.app?.id)
    }

    // MARK: - Reviews

    @ViewBuilder
    private var reviews: some View {
        // Unanswered ones first, each group newest first.
        let latest = appItems.flatMap { item in
            (item.app.flatMap { insights.reviews[$0.id] } ?? []).map { (item: item, review: $0) }
        }
        .sorted { first, second in
            let a = first.review.response == nil, b = second.review.response == nil
            if a != b { return a }
            return (first.review.created ?? .distantPast) > (second.review.created ?? .distantPast)
        }

        if releases.hasAppStoreCredentials {
            Section("Latest Reviews") {
                if latest.isEmpty {
                    Text(isLoading ? "Loading reviews…" : "No written reviews.").foregroundStyle(.secondary)
                }
                ForEach(Array(latest.prefix(8)), id: \.review.id) { entry in
                    link(entry.item, .reviews) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                StarsView(rating: entry.review.rating)
                                Text(entry.review.title).fontWeight(.semibold).lineLimit(1)
                            }
                            Text(entry.review.body).lineLimit(2)
                            Text([entry.item.name,
                                  entry.review.created?.formatted(date: .abbreviated, time: .omitted),
                                  entry.review.response == nil ? "Unanswered" : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var ratings: some View {
        let rated = appItems.compactMap { item in
            item.app.flatMap { insights.ratings[$0.id] }.map { (item: item, rating: $0) }
        }
        .sorted { $0.rating.count > $1.rating.count }

        if !rated.isEmpty {
            Section("Ratings") {
                ForEach(rated, id: \.item.key) { entry in
                    link(entry.item, .reviews) {
                        HStack {
                            Text(entry.item.name).lineLimit(1)
                            Spacer()
                            StarsView(rating: Int(entry.rating.average.rounded()))
                            Text("\(entry.rating.average.formatted(.number.precision(.fractionLength(1)))) (\(entry.rating.count))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Repositories

    @ViewBuilder
    private var issues: some View {
        let newest = hostedItems.flatMap { entry in
            (releases.issueList(entry.remote, open: true) ?? []).map { (item: entry.item, issue: $0) }
        }
        .sorted { ($0.issue.created ?? .distantPast) > ($1.issue.created ?? .distantPast) }

        Section("Newest Issues") {
            if hostedItems.isEmpty {
                Text("Sign in to your Git accounts in Settings to see issues here.").foregroundStyle(.secondary)
            } else if newest.isEmpty {
                Text(isLoading ? "Loading issues…" : "No open issues.").foregroundStyle(.secondary)
            }
            ForEach(Array(newest.prefix(10)), id: \.issue.webURL) { entry in
                link(entry.item, .issues) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.issue.title).lineLimit(2)
                        Text([entry.item.repository?.name, "#\(entry.issue.number)",
                              entry.issue.created?.formatted(date: .abbreviated, time: .omitted)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if failedIssueLists > 0 {
                Label("Issues of ^[\(failedIssueLists) repository](inflect: true) could not be loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var unshipped: some View {
        let waiting = items.compactMap { item in
            item.repository.map { (item: item, count: releases.unshippedCount(for: $0)) }
        }
        .filter { $0.count > 0 }
        .sorted { $0.count > $1.count }

        if !waiting.isEmpty {
            Section("Unshipped Commits") {
                ForEach(waiting, id: \.item.key) { entry in
                    link(entry.item, .overview) {
                        HStack {
                            Text(entry.item.name).lineLimit(1)
                            Spacer()
                            ReleaseBadge(releases: releases, repository: entry.item.repository!)
                        }
                    }
                }
            }
        }
    }

    private func link(_ item: SidebarItem, _ mode: RepositoryDetailMode, @ViewBuilder label: () -> some View) -> some View {
        Button { open(item, mode) } label: {
            label()
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The sidebar row that leads to the dashboard.
struct DashboardRow: View {
    var body: some View {
        Label("Dashboard", systemImage: "square.grid.2x2")
            .padding(.vertical, 2)
    }
}
