import SwiftUI

struct ProceedsSection: View {
    let releases: ReleaseStore
    let mapping: AppStoreMapping?
    @Environment(ProceedsSelection.self) private var selection
    @State private var attempt = 0

    var body: some View {
        @Bindable var selection = selection
        let current = ProceedsSelection.currentYear
        let request = ProceedsSelection.Request(
            year: selection.year, issuer: releases.appStoreKey?.issuerID,
            key: releases.appStoreKey?.keyID, vendor: releases.reportingVendor, attempt: attempt
        )
        Section("Proceeds · \(String(selection.year))\(selection.year == current ? " YTD" : "")") {
            Picker("Calendar year", selection: $selection.year) {
                ForEach(((current - 10)...current).reversed(), id: \.self) { Text(String($0)).tag($0) }
            }
            Text("Sales and Trends proceeds")
            if request.issuer == nil {
                Text("Add an App Store Connect key in Settings.")
            } else if request.vendor.isEmpty {
                Text("Add the Sales and Trends vendor number in Settings.")
            } else {
                LabeledContent("Vendor", value: request.vendor)
                switch selection.phase(for: request) {
                case .loading:
                    ProgressView("Loading reports…")
                case .failed(let failure):
                    Text(failure)
                case .ready(let result):
                    if let latest = result.latest {
                        let sku = mapping?.skuIssuer == request.issuer ? mapping?.sku : nil
                        let amounts = result.totals.amounts(appID: mapping?.appID, sku: sku)
                        let missingSKU = mapping.map {
                            sku == nil && result.totals.skus[$0.appID] == nil && !result.totals.purchases.isEmpty
                        } ?? false
                        if amounts.isEmpty && !missingSKU {
                            Text("0 proceeds in available reports")
                        }
                        ForEach(amounts.keys.sorted(), id: \.self) { currency in
                            LabeledContent(currency, value: amounts[currency]!.formatted(.currency(code: currency)))
                        }
                        if missingSKU {
                            Text("Parent SKU unavailable. Edit and save the app link to include matching purchases.")
                        }
                        let coverage = result.missing ? "Partial coverage" :
                            request.year == current ? "Year to date" : "Complete year"
                        Text("\(coverage) · Latest report \(SalesPeriod.stamp(latest))")
                    } else {
                        Text(request.year == current ? "Reports aren’t available yet." : "No report available for this year.")
                    }
                }
                Button("Refresh Reports") { attempt += 1 }
            }
        }
        .task(id: request) {
            guard let issuer = request.issuer, let key = request.key, !request.vendor.isEmpty else { return }
            await selection.load(request) {
                guard let client = releases.appStoreClient else { throw SalesError.credentials }
                return try await releases.salesReports.year(
                    request.year, account: issuer + "/" + key, vendor: request.vendor, retryUnavailable: request.attempt > 0
                ) { period in
                    try await client.sales(vendor: request.vendor, period: period)
                }
            }
        }
    }
}
