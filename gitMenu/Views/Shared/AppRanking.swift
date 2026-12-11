import SwiftUI

/// How the list of apps is ordered. Revenue and downloads count since the first sale.
enum AppSort: String, CaseIterable, Identifiable {
    case name = "Name"
    case releaseDate = "Release Date"
    case revenue = "Revenue"
    case downloads = "Downloads"

    var id: String { rawValue }
    var needsSales: Bool { self == .revenue || self == .downloads }
}

extension ReleaseStore {
    func loadLifetimeSales() async {
        await insights.loadSales(SalesRange.lifetimeBuckets())
        await loadExchangeRates()
    }

    /// The sales of each app since the first report, its in-app purchases included.
    func lifetimeSales(of apps: [AppStoreApp]) -> [String: SalesSummary] {
        let rows = Dictionary(grouping: SalesRange.lifetimeBuckets().flatMap(insights.rows), by: \.app)
        return Dictionary(apps.map { app in
            (app.id, SalesSummary((rows[app.id] ?? []) + (app.sku.flatMap { rows["sku:\($0)"] } ?? [])))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The number revenue or downloads sort by. Revenue is the developer's proceeds,
    /// estimated in the user's currency.
    func rankingValues(of apps: [AppStoreApp], by sort: AppSort) -> [String: Double] {
        guard sort.needsSales else { return [:] }
        let currency = Locale.current.currency?.identifier ?? "USD"
        return lifetimeSales(of: apps).mapValues { summary in
            sort == .downloads ? summary.units(.download) : exchangeRates?.total(summary.proceeds, in: currency).total ?? 0
        }
    }

    /// Highest first for dates and numbers; names decide ties.
    func sorted(
        _ apps: [AppStoreApp],
        by sort: AppSort,
        values: [String: Double],
        repository: (String) -> Repository?
    ) -> [AppStoreApp] {
        func value(_ app: AppStoreApp) -> Double {
            switch sort {
            case .name: return 0
            case .releaseDate:
                let released = appStatus(app.id, repository: repository(app.id))?.platforms.compactMap(\.releaseDate).max()
                return released?.timeIntervalSinceReferenceDate ?? -.greatestFiniteMagnitude
            case .revenue, .downloads: return values[app.id] ?? -.greatestFiniteMagnitude
            }
        }
        return apps.sorted { first, second in
            let a = value(first), b = value(second)
            return a != b ? a > b : first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }
}

/// The figure an app is sorted by, under its row.
struct AppRankingCaption: View {
    let sort: AppSort
    let value: Double?

    var body: some View {
        if sort.needsSales, let value {
            Text(text(value)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func text(_ value: Double) -> String {
        sort == .downloads
            ? "\(value.formatted(.number.precision(.fractionLength(0)))) downloads"
            : "≈ " + value.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))
    }
}

/// What an app has earned since its first sale.
struct LifetimeRevenueSection: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    var body: some View {
        let summary = releases.lifetimeSales(of: [app])[app.id] ?? SalesSummary([])

        Section {
            HStack(alignment: .firstTextBaseline) {
                MoneyTile(title: "Lifetime Revenue (Proceeds)", amounts: summary.proceeds, releases: releases)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Lifetime Downloads").font(.caption).foregroundStyle(.secondary)
                    Text(summary.units(.download).formatted(.number.precision(.fractionLength(0))))
                        .font(.title2.weight(.semibold))
                }
                .accessibilityElement(children: .combine)
            }
            if releases.insights.isLoadingSales {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading earlier reports; the figures are still growing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: releases.insights.vendorNumber) { await releases.loadLifetimeSales() }
    }
}
