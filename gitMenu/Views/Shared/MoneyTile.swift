import SwiftUI

/// Money from several currencies as one estimate; clicking it lists the amounts.
struct MoneyTile: View {
    let title: String
    let amounts: [String: Double]
    let releases: ReleaseStore

    @State private var showsDetails = false

    private var target: String { Locale.current.currency?.identifier ?? "USD" }
    private var isForeign: Bool { amounts.keys.contains { $0 != target } }

    /// `nil` while there are no rates for any of the amounts.
    private var estimate: (total: Double, missing: [String])? {
        guard let result = releases.exchangeRates?.total(amounts, in: target), result.missing.count < amounts.count else { return nil }
        return result
    }

    var body: some View {
        Group {
            if isForeign {
                Button { showsDetails = true } label: { tile }
                    .buttonStyle(.plain)
                    .help("Show the amounts per currency")
                    .popover(isPresented: $showsDetails) {
                        details.presentationCompactAdaptation(.popover)
                    }
            } else {
                tile
            }
        }
        .task(id: isForeign) { if isForeign { await releases.loadExchangeRates() } }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            if isForeign {
                HStack(spacing: 3) {
                    Text(note)
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var value: String {
        if amounts.isEmpty { return "–" }
        if !isForeign { return format(amounts[target] ?? 0, target) }
        if let estimate { return "≈ " + format(estimate.total, target) }
        // Without rates, the largest figure that is certain.
        let first = amounts.sorted { $0.key == target || $0.value > $1.value && $1.key != target }.first!
        return format(first.value, first.key)
    }

    private var note: String {
        guard let estimate else { return amounts.count > 1 ? "+\(amounts.count - 1) more, not converted" : "Not converted" }
        return estimate.missing.isEmpty ? "Estimate" : "Estimate without \(estimate.missing.joined(separator: ", "))"
    }

    private var details: some View {
        let rates = releases.exchangeRates
        let rows = amounts.map { (currency: $0.key, amount: $0.value, converted: rates?.convert($0.value, from: $0.key, to: target)) }
            .sorted { ($0.converted ?? 0) > ($1.converted ?? 0) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ScrollView {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
                    ForEach(rows, id: \.currency) { row in
                        GridRow {
                            Text(format(row.amount, row.currency)).gridColumnAlignment(.leading)
                            Text(row.converted.map { format($0, target) } ?? "no rate")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let estimate {
                        Divider()
                        GridRow {
                            Text("Total").gridColumnAlignment(.leading)
                            Text("≈ " + format(estimate.total, target))
                        }
                        .fontWeight(.semibold)
                    }
                }
                .monospacedDigit()
            }
            .frame(maxHeight: 260)
            .fixedSize(horizontal: false, vertical: rows.count < 12)
            if let rates {
                Text("An estimate at the rates of \(rates.published.formatted(date: .abbreviated, time: .omitted)). Apple pays out at its own rates.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Rates by Exchange Rate API", destination: ExchangeRates.attributionURL)
                    .font(.caption)
            } else {
                Text("Exchange rates are not available right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func format(_ amount: Double, _ currency: String) -> String {
        amount.formatted(.currency(code: currency))
    }
}
