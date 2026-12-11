import Charts
import SwiftUI

private enum SalesMetric: String, CaseIterable, Identifiable {
    case downloads = "Downloads"
    case inApp = "In-App Purchases"
    case sales = "Sales"
    case proceeds = "Proceeds"
    case updates = "Updates"
    case redownloads = "Redownloads"

    var id: String { rawValue }
    var isMoney: Bool { self == .sales || self == .proceeds }

    func value(_ summary: SalesSummary, currency: String) -> Double {
        switch self {
        case .downloads: return summary.units(.download)
        case .inApp: return summary.units(.inApp)
        case .updates: return summary.units(.update)
        case .redownloads: return summary.units(.redownload)
        case .sales: return summary.sales[currency] ?? 0
        case .proceeds: return summary.proceeds[currency] ?? 0
        }
    }

    func text(_ value: Double, currency: String) -> String {
        isMoney && !currency.isEmpty
            ? value.formatted(.currency(code: currency))
            : value.formatted(.number.precision(.fractionLength(0)))
    }
}

private extension SalesSummary {
    /// The main currency's amount, and how many others there are.
    func headline(proceeds isProceeds: Bool) -> (value: String, note: String?) {
        let currencies = currencies(proceeds: isProceeds)
        guard let main = currencies.first else { return ("–", nil) }
        let amount = (isProceeds ? proceeds : sales)[main] ?? 0
        return (amount.formatted(.currency(code: main)), currencies.count > 1 ? "+\(currencies.count - 1) more currencies" : nil)
    }
}

private extension AppStoreApp {
    func summary(_ rows: [SalesRow]) -> SalesSummary {
        SalesSummary(rows, appID: id, sku: sku)
    }
}

/// One measure over time. Selecting a bar names its value.
private struct SalesChart: View {
    let points: [(date: Date, value: Double)]
    let component: Calendar.Component
    let format: (Double) -> String

    @State private var selected: Date?

    private var selectedPoint: (date: Date, value: Double)? {
        guard let selected else { return nil }
        return points.last { $0.date <= selected }
    }

    private func label(_ date: Date) -> String {
        switch component {
        case .year: return date.formatted(.dateTime.year())
        case .month: return date.formatted(.dateTime.month(.wide).year())
        default: return date.formatted(date: .abbreviated, time: .omitted)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(selectedPoint.map { "\(label($0.date)): \(format($0.value))" } ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
            Chart(points, id: \.date) { point in
                BarMark(x: .value("Date", point.date, unit: component), y: .value("Value", point.value))
                    .cornerRadius(2)
                    .opacity(selectedPoint == nil || selectedPoint?.date == point.date ? 1 : 0.4)
                    .accessibilityLabel(label(point.date))
                    .accessibilityValue(format(point.value))
            }
            .chartXSelection(value: $selected)
        }
    }
}

/// The last 30 days of one app.
struct PerformanceSection: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    @State private var showsHistory = false
    @State private var vendorNumber = ""

    private var insights: InsightsStore { releases.insights }

    var body: some View {
        Section("Performance — Last 30 Days") {
            content
                .task(id: insights.vendorNumber) { await insights.loadSales(SalesRange.month.buckets()) }
                .sheet(isPresented: $showsHistory) {
                    PerformanceHistoryView(releases: releases, app: app)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if insights.vendorNumber.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sales reports need your vendor number, shown in App Store Connect under Payments and Financial Reports.")
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Vendor Number", text: $vendorNumber)
                        .labelsHidden()
                    Button("Save") { insights.vendorNumber = vendorNumber }
                        .disabled(vendorNumber.filter(\.isNumber).isEmpty)
                }
            }
        } else {
            let buckets = SalesRange.month.buckets()
            let total = app.summary(buckets.flatMap(insights.rows))
            let sales = total.headline(proceeds: false)
            let proceeds = total.headline(proceeds: true)

            VStack(alignment: .leading, spacing: 12) {
                if let error = insights.salesError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .topLeading)], alignment: .leading, spacing: 12) {
                    tile("Downloads", SalesMetric.downloads.text(total.units(.download), currency: ""))
                    tile("In-App Purchases", SalesMetric.inApp.text(total.units(.inApp), currency: ""))
                    tile("Sales", sales.value, sales.note)
                    tile("Proceeds", proceeds.value, proceeds.note)
                    tile("Updates", SalesMetric.updates.text(total.units(.update), currency: ""))
                }
                Text("Downloads per day").font(.caption.weight(.semibold))
                SalesChart(
                    points: buckets.map { ($0.start, app.summary(insights.rows($0)).units(.download)) },
                    component: .day,
                    format: { SalesMetric.downloads.text($0, currency: "") }
                )
                .frame(height: 100)
                HStack {
                    Button("Show History") { showsHistory = true }
                    if insights.isLoadingSales { ProgressView().controlSize(.small) }
                }
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Any measure over a longer time, by period and by country.
struct PerformanceHistoryView: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    @Environment(\.dismiss) private var dismiss
    @State private var range = SalesRange.year
    @State private var metric = SalesMetric.downloads
    @State private var currency = ""

    private var insights: InsightsStore { releases.insights }

    var body: some View {
        let buckets = range.buckets()
        let total = app.summary(buckets.flatMap(insights.rows))
        let currencies = metric.isMoney ? total.currencies(proceeds: metric == .proceeds) : []
        let currency = currencies.contains(self.currency) ? self.currency : currencies.first ?? ""
        let points = buckets.map { (date: $0.start, value: metric.value(app.summary(insights.rows($0)), currency: currency)) }
        let sum = metric.value(total, currency: currency)

        NavigationStack {
            Form {
                Section {
                    Picker("Period", selection: $range) {
                        ForEach(SalesRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Picker("Measure", selection: $metric) {
                        ForEach(SalesMetric.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if currencies.count > 1 {
                        Picker("Currency", selection: Binding(get: { currency }, set: { self.currency = $0 })) {
                            ForEach(currencies, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    if let error = insights.salesError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Section {
                    HStack {
                        Text(metric.isMoney && metric.text(sum, currency: currency) == "" ? "–" : metric.text(sum, currency: currency))
                            .font(.title.weight(.semibold))
                        Spacer()
                        if insights.isLoadingSales { ProgressView().controlSize(.small) }
                    }
                    SalesChart(points: points, component: range.component) { metric.text($0, currency: currency) }
                        .frame(height: 220)
                    if currencies.count > 1 {
                        Text("Only amounts in \(currency); currencies are not converted.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("By Country or Region") {
                    let countries = total.byCountry
                        .map { (code: $0.country, value: metric.value($0.summary, currency: currency)) }
                        .filter { $0.value != 0 }
                        .sorted { $0.value > $1.value }
                    if countries.isEmpty {
                        Text(insights.isLoadingSales ? "Loading…" : "Nothing in this period.").foregroundStyle(.secondary)
                    }
                    ForEach(countries, id: \.code) { country in
                        LabeledContent(
                            Locale.current.localizedString(forRegionCode: country.code) ?? country.code,
                            value: metric.text(country.value, currency: currency)
                        )
                    }
                }
                Section {
                    DisclosureGroup("By Date") {
                        ForEach(points.reversed(), id: \.date) { point in
                            LabeledContent(
                                point.date.formatted(range.component == .year ? .dateTime.year() : range.component == .month ? .dateTime.month().year() : .dateTime.day().month().year()),
                                value: metric.text(point.value, currency: currency)
                            )
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(app.name)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 640, height: 640)
        #endif
        .task(id: range) { await insights.loadSales(range.buckets()) }
    }
}
