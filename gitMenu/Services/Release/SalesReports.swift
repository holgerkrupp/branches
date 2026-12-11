import Foundation

nonisolated public enum SalesKind: String, Codable, Sendable, CaseIterable {
    case download, redownload, update, inApp, other

    /// Apple's product type identifiers; a leading `F` marks Mac products.
    public init(productType: String) {
        let type = productType.trimmingCharacters(in: .whitespaces).uppercased()
        switch type {
        case "1", "1F", "1T", "1E", "1EP", "1EU", "F1", "1-B", "F1-B": self = .download
        case "3", "3F", "3T", "F3": self = .redownload
        case "7", "7F", "7T", "F7": self = .update
        default: self = type.hasPrefix("IA") || type.hasPrefix("FI") ? .inApp : .other
        }
    }
}

/// Units of one kind of product in one country, with their money in the report's currencies.
nonisolated public struct SalesRow: Codable, Hashable, Sendable {
    /// The app's Apple ID, or `sku:<parent>` for an in-app purchase.
    public var app: String
    public var kind: SalesKind
    public var country: String
    public var units: Double
    /// What customers paid, in `salesCurrency`.
    public var sales: Double
    public var salesCurrency: String
    /// What the developer receives, in `proceedsCurrency`.
    public var proceeds: Double
    public var proceedsCurrency: String
}

nonisolated public enum SalesReport {
    /// Reads a summary sales report and adds up equal rows.
    public static func rows(tsv: String) -> [SalesRow] {
        var lines = tsv.split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next() else { return [] }
        let names = header.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let column = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

        var result: [SalesRow] = []
        var positions: [String: Int] = [:]
        while let line = lines.next() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            func value(_ name: String) -> String {
                column[name].flatMap { $0 < fields.count ? fields[$0] : nil } ?? ""
            }
            guard let units = Double(value("Units")) else { continue }
            let kind = SalesKind(productType: value("Product Type Identifier"))
            let parent = value("Parent Identifier")
            let row = SalesRow(
                app: parent.isEmpty ? value("Apple Identifier") : "sku:\(parent)",
                kind: kind,
                country: value("Country Code"),
                units: units,
                // Refunds have negative units.
                sales: abs(Double(value("Customer Price")) ?? 0) * units,
                salesCurrency: value("Customer Currency"),
                proceeds: abs(Double(value("Developer Proceeds")) ?? 0) * units,
                proceedsCurrency: value("Currency of Proceeds")
            )
            let key = [row.app, kind.rawValue, row.country, row.salesCurrency, row.proceedsCurrency].joined(separator: "|")
            if let index = positions[key] {
                result[index].units += row.units
                result[index].sales += row.sales
                result[index].proceeds += row.proceeds
            } else {
                positions[key] = result.count
                result.append(row)
            }
        }
        return result
    }

    /// Reports arrive as gzip files.
    public static func text(from data: Data) throws -> String {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b else {
            return String(decoding: data, as: UTF8.self)
        }
        let flags = bytes[3]
        var start = 10
        if flags & 4 != 0, start + 1 < bytes.count { start += 2 + Int(bytes[start]) + Int(bytes[start + 1]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while start < bytes.count, bytes[start] != 0 { start += 1 }
            start += 1
        }
        if flags & 2 != 0 { start += 2 }
        guard start < bytes.count - 8 else { throw AppStoreConnectError.invalidResponse }
        let deflated = Data(bytes[start..<(bytes.count - 8)])
        let inflated = try (deflated as NSData).decompressed(using: .zlib)
        return String(decoding: inflated as Data, as: UTF8.self)
    }
}

/// One report to fetch. `fallback` covers it while Apple has not published it yet.
nonisolated public struct SalesPeriod: Hashable, Sendable, Identifiable {
    public enum Frequency: String, Sendable { case daily = "DAILY", monthly = "MONTHLY", yearly = "YEARLY" }

    public let frequency: Frequency
    /// `yyyy-MM-dd`, `yyyy-MM` or `yyyy`.
    public let date: String
    public var fallback: [SalesPeriod] = []

    public var id: String { "\(frequency.rawValue):\(date)" }
}

/// One bar of a chart.
nonisolated public struct SalesBucket: Hashable, Sendable, Identifiable {
    public let start: Date
    public let periods: [SalesPeriod]
    public var id: Date { start }
}

nonisolated public enum SalesRange: String, CaseIterable, Identifiable, Sendable {
    case month = "30 Days"
    case quarter = "90 Days"
    case year = "12 Months"
    case all = "Years"

    public var id: String { rawValue }

    public var component: Calendar.Component {
        switch self {
        case .month, .quarter: return .day
        case .year: return .month
        case .all: return .year
        }
    }

    /// Every year the App Store has existed.
    public static func lifetimeBuckets(now: Date = Date()) -> [SalesBucket] {
        SalesRange.all.buckets(now: now, years: max(1, Calendar(identifier: .gregorian).component(.year, from: now) - 2008))
    }

    /// Oldest first. Apple dates reports in Pacific time and publishes up to yesterday.
    public func buckets(now: Date = Date(), years: Int = 5) -> [SalesBucket] {
        var apple = Calendar(identifier: .gregorian)
        apple.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let today = apple.dateComponents([.year, .month, .day], from: now)
        // Plain dates from here on, shown in the user's own time zone.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.date(from: today)!
        let thisMonth = calendar.date(from: DateComponents(year: today.year, month: today.month, day: 1))!

        func text(_ date: Date, _ parts: Int) -> String {
            let value = calendar.dateComponents([.year, .month, .day], from: date)
            return [String(format: "%04d", value.year!), String(format: "%02d", value.month!), String(format: "%02d", value.day!)]
                .prefix(parts).joined(separator: "-")
        }
        func days(from start: Date, to end: Date) -> [SalesPeriod] {
            var result: [SalesPeriod] = []
            var date = start
            while date < end {
                result.append(SalesPeriod(frequency: .daily, date: text(date, 3)))
                date = calendar.date(byAdding: .day, value: 1, to: date)!
            }
            return result
        }
        /// A month before the current one; only the last may still be unpublished.
        func monthReport(_ start: Date) -> SalesPeriod {
            let next = calendar.date(byAdding: .month, value: 1, to: start)!
            return SalesPeriod(frequency: .monthly, date: text(start, 2), fallback: next == thisMonth ? days(from: start, to: next) : [])
        }
        func months(_ count: Int, before date: Date) -> [Date] {
            (0..<count).map { calendar.date(byAdding: .month, value: $0 - count, to: date)! }
        }

        switch self {
        case .month, .quarter:
            return (1...(self == .month ? 30 : 90)).reversed().map { offset in
                let date = calendar.date(byAdding: .day, value: -offset, to: day)!
                return SalesBucket(start: date, periods: [SalesPeriod(frequency: .daily, date: text(date, 3))])
            }
        case .year:
            return months(11, before: thisMonth).map { SalesBucket(start: $0, periods: [monthReport($0)]) }
                + [SalesBucket(start: thisMonth, periods: days(from: thisMonth, to: day))]
        case .all:
            let thisYear = calendar.date(from: DateComponents(year: today.year, month: 1, day: 1))!
            let past = (1...years).reversed().map { offset in
                let start = calendar.date(byAdding: .year, value: -offset, to: thisYear)!
                // Last year's report appears some days into January.
                let fallback = offset == 1 ? months(12, before: thisYear).map(monthReport) : []
                return SalesBucket(start: start, periods: [SalesPeriod(frequency: .yearly, date: text(start, 1), fallback: fallback)])
            }
            let current = months(today.month! - 1, before: thisMonth).map(monthReport) + days(from: thisMonth, to: day)
            return past + [SalesBucket(start: thisYear, periods: current)]
        }
    }
}

/// Totals of a set of rows. Currencies are never converted or added to each other.
nonisolated public struct SalesSummary: Sendable {
    public let rows: [SalesRow]

    public init(_ rows: [SalesRow]) { self.rows = rows }

    /// The rows of one app, including its in-app purchases.
    public init(_ rows: [SalesRow], appID: String, sku: String?) {
        let parent = sku.map { "sku:\($0)" }
        self.rows = rows.filter { $0.app == appID || $0.app == parent }
    }

    public func units(_ kind: SalesKind) -> Double {
        rows.reduce(0) { $0 + ($1.kind == kind ? $1.units : 0) }
    }

    public var sales: [String: Double] { money(\.salesCurrency, \.sales) }
    public var proceeds: [String: Double] { money(\.proceedsCurrency, \.proceeds) }

    private func money(_ currency: KeyPath<SalesRow, String>, _ amount: KeyPath<SalesRow, Double>) -> [String: Double] {
        rows.reduce(into: [:]) { result, row in
            guard row[keyPath: amount] != 0, !row[keyPath: currency].isEmpty else { return }
            result[row[keyPath: currency], default: 0] += row[keyPath: amount]
        }
    }

    /// Currencies with money, the one with the most paid units first.
    public func currencies(proceeds: Bool) -> [String] {
        let currency: KeyPath<SalesRow, String> = proceeds ? \.proceedsCurrency : \.salesCurrency
        let amount: KeyPath<SalesRow, Double> = proceeds ? \.proceeds : \.sales
        let units: [String: Double] = rows.reduce(into: [:]) { result, row in
            if row[keyPath: amount] != 0 { result[row[keyPath: currency], default: 0] += abs(row.units) }
        }
        return units.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    public var byCountry: [(country: String, summary: SalesSummary)] {
        Dictionary(grouping: rows, by: \.country)
            .map { ($0.key, SalesSummary($0.value)) }
            .sorted {
                let a = $0.1.units(.download) + $0.1.units(.inApp), b = $1.1.units(.download) + $1.1.units(.inApp)
                return a != b ? a > b : $0.0 < $1.0
            }
    }
}
