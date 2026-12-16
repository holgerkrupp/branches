import SwiftUI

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
    @State private var detail: Detail?

    /// What a tile, stage or "more" row opens.
    private enum Detail: Identifiable {
        case attention, proceeds, downloads, unshipped, lifetime, backlog, reviews, nextSteps, ratings
        case stage(ReleaseStage)

        var id: String {
            if case let .stage(stage) = self { return "stage-" + stage.rawValue }
            return String(describing: self)
        }
    }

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
            VStack(spacing: 12) {
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading reviews, issues and sales…").foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let error = insights.salesError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                tiles
                pipeline
                OverviewRow {
                    backlog
                    WorkNextCard(releases: releases, items: items, open: open)
                }
                OverviewRow {
                    lifetimeCard
                    unshippedCard
                }
            }
            .sheet(item: $detail) { detail in
                sheet(for: detail)
            }
        } content: {
            assistant
            more
        }
        .navigationTitle("Dashboard")
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await CachingTransport.$asksServer.withValue(true) { await load(again: true) } } }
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

    private var more: some View {
        Section("More") {
            if releases.hasAppStoreCredentials {
                Button("Latest Reviews", systemImage: "star.bubble") { detail = .reviews }
                    .buttonStyle(.bordered)
                Button("Ratings", systemImage: "star") { detail = .ratings }
                    .buttonStyle(.bordered)
            }
            Button("Next Plan Steps", systemImage: "checklist") { detail = .nextSteps }
                .buttonStyle(.bordered)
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

    // MARK: - Cards

    private struct Figures {
        var days = 0
        var loadedDays = 0
        var byApp: [(item: SidebarItem, summary: SalesSummary)] = []
    }

    private var month: Figures {
        let buckets = SalesRange.month.buckets()
        let loaded = buckets.filter(insights.hasReports)
        let rows = loaded.flatMap(insights.rows)
        return Figures(days: buckets.count, loadedDays: loaded.count, byApp: appItems.compactMap { item in
            item.app.map { (item, SalesSummary(rows, appID: $0.id, sku: $0.sku)) }
        })
    }

    private var tiles: some View {
        let figures = month
        let hasSales = !insights.vendorNumber.isEmpty && figures.loadedDays > 0 && !figures.byApp.isEmpty
        let downloads = figures.byApp.reduce(0) { $0 + $1.summary.units(.download) }
        let versions = versions
        let unchecked = appItems.filter { status(of: $0) == nil }.count
        let attention = versions.filter { ReleaseStage.needsAttention($0.version.state) }
        let waiting = unshippedRepositories
        let counted = waiting.compactMap(\.count)

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .top)], spacing: 12) {
            OverviewMetricTile(
                title: "Needs attention",
                value: appItems.isEmpty || unchecked == appItems.count ? nil : attention.count.formatted(),
                detail: attentionDetail(attention, unchecked: unchecked),
                tint: attention.isEmpty ? .primary : .red
            ) { detail = .attention }
            OverviewMetricTile(
                title: "Proceeds, 30 days",
                value: hasSales ? money(Self.sum(figures.byApp.map(\.summary.proceeds))) : nil,
                detail: proceedsDetail(figures)
            ) { detail = .proceeds }
            OverviewMetricTile(
                title: "Downloads, 30 days",
                value: hasSales ? downloads.formatted(.number.precision(.fractionLength(0))) : nil,
                detail: salesGap(figures) ?? String(localized: "All apps")
            ) { detail = .downloads }
            OverviewMetricTile(
                title: "Unshipped commits",
                value: counted.isEmpty ? nil : counted.reduce(0, +).formatted(),
                detail: unshippedDetail(total: waiting.count, counted: counted.count),
                tint: counted.reduce(0, +) > 0 ? .orange : .primary
            ) { detail = .unshipped }
        }
    }

    private func attentionDetail(_ attention: [Version], unchecked: Int) -> String {
        if appItems.isEmpty { return String(localized: "No App Store apps") }
        var parts: [String] = []
        if let first = attention.first {
            parts.append("\(first.version.stateTitle): \(first.item.name) \(first.platform.title)")
        }
        if unchecked > 0 {
            parts.append(releases.hasAppStoreCredentials
                ? String(localized: "Release state not loaded for \(unchecked) of \(appItems.count) apps")
                : String(localized: "Not connected to App Store Connect"))
        }
        return parts.isEmpty ? String(localized: "Nothing is waiting on you") : parts.joined(separator: "\n")
    }

    /// Why sales figures are missing or partial; `nil` when they are complete.
    private func salesGap(_ figures: Figures) -> String? {
        if !releases.hasAppStoreCredentials { return String(localized: "Not connected to App Store Connect") }
        if insights.vendorNumber.isEmpty { return String(localized: "Add your vendor number on an app's overview") }
        if appItems.isEmpty { return String(localized: "No App Store apps") }
        if figures.loadedDays == 0 { return String(localized: "Sales reports not loaded") }
        if figures.loadedDays < figures.days { return String(localized: "Incomplete: \(figures.loadedDays) of \(figures.days) days loaded") }
        return nil
    }

    private func proceedsDetail(_ figures: Figures) -> String {
        var parts: [String] = []
        if let gap = salesGap(figures) { parts.append(gap) }
        let apps = appItems.compactMap(\.app)
        let lifetime = Self.sum(releases.lifetimeSales(of: apps).values.map(\.proceeds))
        if !insights.vendorNumber.isEmpty, !lifetime.isEmpty, let text = money(lifetime) {
            parts.append(SalesRange.lifetimeBuckets().allSatisfy(insights.hasReports)
                ? String(localized: "\(text) lifetime")
                : String(localized: "At least \(text) lifetime"))
        }
        return parts.isEmpty ? String(localized: "All apps") : parts.joined(separator: "\n")
    }

    /// Amounts as one estimate in the user's currency; `nil` when none can be converted.
    private func money(_ amounts: [String: Double]) -> String? {
        if amounts.keys.allSatisfy({ $0 == currency }) {
            return (amounts[currency] ?? 0).formatted(.currency(code: currency))
        }
        guard let result = releases.exchangeRates?.total(amounts, in: currency), result.missing.count < amounts.count else { return nil }
        let text = "≈ " + result.total.formatted(.currency(code: currency))
        return result.missing.isEmpty ? text : text + " " + String(localized: "without \(result.missing.formatted(.list(type: .and)))")
    }

    private var unshippedRepositories: [(item: SidebarItem, count: Int?)] {
        items.compactMap { item in
            guard let repository = item.repository, let mapping = releases.mapping(for: repository),
                  !subscriptionManager.isAppLocked(mapping.appID, linked: releases.linkedApps) else { return nil }
            let known = releases.unshippedStates(for: repository).values.contains { $0.count != nil }
            return (item, known ? releases.unshippedCount(for: repository) : nil)
        }
    }

    private func unshippedDetail(total: Int, counted: Int) -> String {
        if total == 0 { return String(localized: "No repositories linked to an app") }
        if counted < total { return String(localized: "Incomplete: \(counted) of \(total) repositories counted") }
        return String(localized: "Across all linked repositories")
    }

    private var pipeline: some View {
        let versions = versions
        let stages = ReleaseStage.allCases.filter { stage in
            stage != .other || versions.contains { ReleaseStage(state: $0.version.state) == .other }
        }
        let unchecked = appItems.filter { status(of: $0) == nil }.count
        return OverviewCard("Release pipeline") {
            OverviewRow(minimumWidth: stages.count > 3 ? 150 : 190) {
                ForEach(stages) { stage in
                    PipelineStageColumn(
                        stage: stage,
                        isKnown: unchecked < appItems.count,
                        entries: versions.filter { ReleaseStage(state: $0.version.state) == stage }.map { entry in
                            PipelineStageColumn.Entry(
                                id: entry.id, name: entry.item.name,
                                detail: stage == .other
                                    ? "\(entry.version.stateTitle) · \(entry.platform.title) \(entry.version.versionString)"
                                    : "\(entry.platform.title) \(entry.version.versionString)",
                                open: { open(entry.item, .overview) }
                            )
                        },
                        showAll: { detail = .stage(stage) }
                    )
                }
            }
            if appItems.isEmpty {
                Text("No App Store apps").font(.caption).foregroundStyle(.secondary)
            } else if unchecked > 0 {
                Label("Incomplete: the release state of ^[\(unchecked) app](inflect: true) is not loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var backlogBars: [OverviewBar] {
        let source = releases.workNextSource(for: items)
        let byScope = Dictionary(grouping: source.entries.filter { $0.triage.priority != .notNow }, by: \.scope)
        return items.compactMap { item -> (bar: OverviewBar, total: Int)? in
            guard let entries = byScope[item.key], !entries.isEmpty else { return nil }
            let remote = item.repository.flatMap(releases.remoteRef)
            let isCut = remote.map { !releases.isIssueListComplete($0, open: true) } ?? false
            let counts = WorkPriority.backlog.map { priority in
                (priority, entries.filter { $0.triage.priority == priority }.count)
            }
            let spoken = counts.filter { $0.1 > 0 }.map { "\($0.0.title): \($0.1)" }.formatted(.list(type: .and))
            return (OverviewBar(
                id: item.key, name: item.name, value: entries.count.formatted() + (isCut ? "+" : ""),
                segments: counts.map { .init(id: $0.0.rawValue, value: Double($0.1), color: $0.0.backlogColor) },
                accessibilityValue: isCut ? String(localized: "At least \(spoken)") : spoken
            ), entries.count)
        }
        .sorted { $0.total > $1.total }
        .map(\.bar)
    }

    private var backlog: some View {
        let bars = backlogBars
        let source = releases.workNextSource(for: items)
        let cut = hostedItems.contains { !releases.isIssueListComplete($0.remote, open: true) }
        return OverviewCard("Open backlog by app", action: { detail = .backlog }) {
            OverviewBars(bars: Array(bars.prefix(5)), open: openBacklog)
            if !bars.isEmpty { PriorityLegend() }
            if failedIssueLists > 0 {
                Label("Issues of ^[\(failedIssueLists) repository](inflect: true) could not be loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !source.isComplete {
                Label("Incomplete: some issue lists are not loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if cut {
                Label("Incomplete: + marks repositories with more issues than are loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if bars.isEmpty {
                Text("No open issues or plan tasks.").foregroundStyle(.secondary)
            }
            if hostedItems.isEmpty {
                Text("Sign in to your Git accounts in Settings to include issues.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func openBacklog(_ bar: OverviewBar) {
        guard let item = items.first(where: { $0.key == bar.id }) else { return }
        show(item, hostedItems.contains { $0.item.key == item.key } ? .issues : .plan)
    }

    private var lifetimeBars: [OverviewBar] {
        guard !insights.vendorNumber.isEmpty else { return [] }
        let lifetime = releases.lifetimeSales(of: appItems.compactMap(\.app))
        return appItems.compactMap { item -> (item: SidebarItem, value: Double)? in
            guard let app = item.app, let summary = lifetime[app.id],
                  let value = releases.exchangeRates?.total(summary.proceeds, in: currency).total, value > 0 else { return nil }
            return (item, value)
        }
        .sorted { $0.value > $1.value }
        .map { bar($0.item, value: $0.value, text: "≈ " + $0.value.formatted(.currency(code: currency)), color: .blue) }
    }

    private var lifetimeCard: some View {
        let bars = lifetimeBars
        let rest = bars.dropFirst(5).reduce(0) { $0 + $1.segments.reduce(0) { $0 + $1.value } }
        let others = bars.count > 5 ? [OverviewBar(
            id: "others", name: String(localized: "All others"),
            value: "≈ " + rest.formatted(.currency(code: currency)),
            segments: [.init(id: "others", value: rest, color: .gray)]
        )] : []
        return OverviewCard("Lifetime proceeds", action: { detail = .lifetime }) {
            OverviewBars(bars: Array(bars.prefix(5)) + others) { bar in
                if bar.id == "others" { detail = .lifetime } else { openOverview(bar) }
            }
            if let gap = salesGap(Figures()), !releases.hasAppStoreCredentials || insights.vendorNumber.isEmpty || appItems.isEmpty {
                Text(gap).foregroundStyle(.secondary)
            } else if !SalesRange.lifetimeBuckets().allSatisfy(insights.hasReports) {
                Label("Incomplete: not all sales reports are loaded.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if bars.isEmpty {
                Text(releases.exchangeRates == nil ? "Exchange rates are not available right now." : "No proceeds yet.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var unshippedBars: [OverviewBar] {
        unshippedRepositories
            .compactMap { entry in entry.count.map { (item: entry.item, count: $0) } }
            .filter { $0.count > 0 }
            .sorted { $0.count > $1.count }
            .map { bar($0.item, value: Double($0.count), text: $0.count.formatted(), color: .orange) }
    }

    private var unshippedCard: some View {
        let bars = unshippedBars
        let repositories = unshippedRepositories
        let counted = repositories.compactMap(\.count).count
        return OverviewCard("Waiting to ship (commits)", action: { detail = .unshipped }) {
            OverviewBars(bars: Array(bars.prefix(5)), open: openOverview)
            if counted < repositories.count || repositories.isEmpty {
                Text(unshippedDetail(total: repositories.count, counted: counted))
                    .font(.caption).foregroundStyle(.secondary)
            } else if bars.isEmpty {
                Text("Everything has shipped.").foregroundStyle(.secondary)
            }
        }
    }

    private func bar(_ item: SidebarItem, value: Double, text: String, color: Color) -> OverviewBar {
        OverviewBar(id: item.key, name: item.name, value: text, segments: [.init(id: item.key, value: value, color: color)])
    }

    private func openOverview(_ bar: OverviewBar) {
        guard let item = items.first(where: { $0.key == bar.id }) else { return }
        show(item, .overview)
    }

    /// Opens an entry, leaving any sheet first.
    private func show(_ item: SidebarItem, _ mode: RepositoryDetailMode) {
        detail = nil
        open(item, mode)
    }

    // MARK: - Details

    @ViewBuilder
    private func sheet(for detail: Detail) -> some View {
        switch detail {
        case .attention:
            versionSheet("Needs Attention", versions.filter { ReleaseStage.needsAttention($0.version.state) }, empty: "No loaded release is waiting on you.")
        case let .stage(stage):
            versionSheet(stage.title, versions.filter { ReleaseStage(state: $0.version.state) == stage }, empty: "No loaded version is in this stage.")
        case .proceeds:
            let figures = month
            listSheet("Proceeds, 30 Days") {
                gapRow(salesGap(figures))
                if figures.loadedDays > 0 {
                    ForEach(figures.byApp.filter { !$0.summary.proceeds.isEmpty }, id: \.item.key) { entry in
                        valueRow(entry.item, money(entry.summary.proceeds) ?? "—")
                    }
                }
            }
        case .downloads:
            let figures = month
            listSheet("Downloads, 30 Days") {
                gapRow(salesGap(figures))
                if figures.loadedDays > 0 {
                    ForEach(figures.byApp.sorted { $0.summary.units(.download) > $1.summary.units(.download) }, id: \.item.key) { entry in
                        valueRow(entry.item, entry.summary.units(.download).formatted(.number.precision(.fractionLength(0))))
                    }
                }
            }
        case .unshipped:
            listSheet("Unshipped Commits") {
                ForEach(unshippedRepositories.sorted { ($0.count ?? -1) > ($1.count ?? -1) }, id: \.item.key) { entry in
                    valueRow(entry.item, entry.count?.formatted() ?? String(localized: "Not counted"))
                }
            }
        case .lifetime:
            listSheet("Lifetime Proceeds") {
                Section {
                    OverviewBars(bars: lifetimeBars, open: openOverview)
                }
            }
        case .backlog:
            listSheet("Open Backlog by App") {
                Section {
                    OverviewBars(bars: backlogBars, open: openBacklog)
                    PriorityLegend()
                }
            }
        case .reviews:
            listSheet("Latest Reviews") { reviews }
        case .nextSteps:
            listSheet("Next Plan Steps") { nextSteps }
        case .ratings:
            listSheet("Ratings") { ratings }
        }
    }

    private func listSheet(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        let rows = content()
        return OverviewSheet(title: title) {
            Form { rows }
                .formStyle(.grouped)
        }
    }

    private func versionSheet(_ title: LocalizedStringKey, _ versions: [Version], empty: LocalizedStringKey) -> some View {
        listSheet(title) {
            if versions.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(versions) { entry in
                link(entry.item, .overview) {
                    HStack {
                        Image(systemName: entry.version.symbolName)
                            .foregroundStyle(entry.version.tint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.item.name)
                            Text("\(entry.platform.title) \(entry.version.versionString) · \(entry.version.stateTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func gapRow(_ text: String?) -> some View {
        if let text {
            Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        }
    }

    private func valueRow(_ item: SidebarItem, _ value: String) -> some View {
        link(item, .overview) {
            HStack {
                Text(item.name)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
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
    }

    private func status(of item: SidebarItem) -> AppStoreStatus? {
        item.repository.flatMap { releases.status(for: $0) }
            ?? item.app.flatMap { releases.appStatus($0.id, repository: nil) }
    }

    private var versions: [Version] {
        appItems.flatMap { item -> [Version] in
            (status(of: item)?.platforms ?? []).compactMap { platform in
                guard let current = platform.current, !current.isLive else { return nil }
                return Version(item: item, platform: platform.platform, version: current)
            }
        }
        .sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
    }

    // MARK: - Plans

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

    private func link(_ item: SidebarItem, _ mode: RepositoryDetailMode, @ViewBuilder label: () -> some View) -> some View {
        Button { show(item, mode) } label: {
            label()
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension ReleaseStage {
    var title: LocalizedStringKey {
        switch self {
        case .preparing: return "Preparing"
        case .waiting: return "Waiting for review"
        case .rejected: return "Rejected"
        case .other: return "Other states"
        }
    }

    var symbolName: String {
        switch self {
        case .preparing: return "pencil.circle.fill"
        case .waiting: return "clock.fill"
        case .rejected: return "xmark.octagon.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .preparing: return .gray
        case .waiting: return .orange
        case .rejected: return .red
        case .other: return .blue
        }
    }
}

/// One stage of the release pipeline with the first few versions in it.
private struct PipelineStageColumn: View {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let detail: String
        let open: () -> Void
    }

    let stage: ReleaseStage
    /// `false` while no app's release state is loaded, when a count of zero would mislead.
    let isKnown: Bool
    let entries: [Entry]
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(stage.tint).frame(height: 3).accessibilityHidden(true)
            Button(action: showAll) {
                HStack {
                    Label {
                        Text(stage.title)
                    } icon: {
                        Image(systemName: stage.symbolName).foregroundStyle(stage.tint)
                    }
                    Spacer(minLength: 4)
                    Text(isKnown ? entries.count.formatted() : "—")
                        .bold()
                        .monospacedDigit()
                        .accessibilityLabel(isKnown ? entries.count.formatted() : String(localized: "Not available"))
                    Image(systemName: "chevron.forward").imageScale(.small).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .font(.caption)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .touchTarget()
            ForEach(entries.prefix(3)) { entry in
                Button(action: entry.open) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).font(.callout.weight(.medium)).lineLimit(1)
                        Text(entry.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(stage.tint.opacity(0.1), in: .rect(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .touchTarget()
            }
            if entries.count > 3 {
                Button("\(entries.count - 3) more", action: showAll)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .touchTarget()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The sidebar row that leads to the dashboard.
struct DashboardRow: View {
    var body: some View {
        Label("Dashboard", systemImage: "square.grid.2x2")
            .padding(.vertical, 2)
    }
}
