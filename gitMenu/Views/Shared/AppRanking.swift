import SwiftUI

/// How the sidebar is ordered. Revenue and downloads count since the first sale.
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
