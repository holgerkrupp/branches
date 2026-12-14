import Foundation
import zlib

nonisolated enum SalesError: LocalizedError {
    case access, credentials, invalid, fetch(Int)

    var errorDescription: String? {
        switch self {
        case .access: "This key lacks access to Sales and Trends reports for this vendor."
        case .credentials: "Check the App Store Connect key in Settings."
        case .invalid: "The sales report could not be read."
        case .fetch(let status): "Couldn’t download the sales report (HTTP \(status))."
        }
    }
}

nonisolated struct SalesPeriod: Hashable, Sendable {
    let frequency: String
    let start: Date
    let end: Date

    static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return result
    }

    static func stamp(_ date: Date, report: Bool = false) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        if report { return String(format: "%02d/%02d/%04d", parts.month!, parts.day!, parts.year!) }
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func periods(year: Int, today: Date, annual: Bool) -> [Self] {
        let cal = calendar
        let cutoff = cal.startOfDay(for: today)
        var cursor = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        var periods: [Self] = []
        while cursor < cutoff && cal.component(.year, from: cursor) == year {
            let monthEnd = cal.date(byAdding: .month, value: 1, to: cursor)!
            let yearly = annual && year < cal.component(.year, from: today)
            let monthly = monthEnd <= cutoff
            let next = yearly ? cal.date(byAdding: .year, value: 1, to: cursor)! :
                monthly ? monthEnd : cal.date(byAdding: .day, value: 1, to: cursor)!
            periods.append(Self(frequency: yearly ? "YEARLY" : monthly ? "MONTHLY" : "DAILY",
                                start: cursor, end: cal.date(byAdding: .day, value: -1, to: next)!))
            cursor = next
        }
        return periods
    }
}

nonisolated struct SalesTotals: Sendable {
    typealias Money = [String: Decimal]
    var portfolio: Money = [:]
    var direct: [String: Money] = [:]
    var purchases: [String: Money] = [:]
    var skus: [String: Set<String>] = [:]

    func amounts(appID: String?, sku: String?) -> Money {
        guard let appID else { return portfolio }
        var result = direct[appID] ?? [:]
        var identifiers = skus[appID] ?? []
        if let sku { identifiers.insert(sku) }
        for identifier in identifiers {
            result.merge(purchases[identifier] ?? [:], uniquingKeysWith: +)
        }
        return result
    }

    mutating func include(_ other: Self) {
        portfolio.merge(other.portfolio, uniquingKeysWith: +)
        for (id, money) in other.direct { direct[id, default: [:]].merge(money, uniquingKeysWith: +) }
        for (sku, money) in other.purchases { purchases[sku, default: [:]].merge(money, uniquingKeysWith: +) }
        for (id, values) in other.skus { skus[id, default: []].formUnion(values) }
    }

    static func parse(_ data: Data, period: SalesPeriod) throws -> Self {
        let bytes = data.starts(with: [0x1f, 0x8b]) ? try gunzip(data) : data
        guard let text = String(data: bytes, encoding: .utf8) else { throw SalesError.invalid }
        var lines = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
            .split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next() else { throw SalesError.invalid }
        let columns = header.components(separatedBy: "\t")
        let names = ["Units", "Developer Proceeds", "Currency of Proceeds", "Apple Identifier",
                     "SKU", "Parent Identifier", "Begin Date", "End Date"]
        let indices = try names.map { name in
            guard let i = columns.firstIndex(of: name) else { throw SalesError.invalid }
            return i
        }
        var result = Self()
        let begin = SalesPeriod.stamp(period.start, report: true)
        let end = SalesPeriod.stamp(period.end, report: true)
        while let line = lines.next() {
            let fields = line.components(separatedBy: "\t")
            guard fields.count == columns.count else { throw SalesError.invalid }
            let values = indices.map { fields[$0] }
            guard values[6] == begin, values[7] == end,
                  let units = number(values[0]), let proceeds = number(values[1]) else { throw SalesError.invalid }
            // Apple signs the units on refunds. Developer Proceeds is per unit.
            let amount = units * proceeds
            let currency = values[2]
            let id = values[3], sku = values[4], parent = values[5]
            if parent.isEmpty, !id.isEmpty, !sku.isEmpty { result.skus[id, default: []].insert(sku) }
            if currency.isEmpty && amount == 0 { continue }
            guard currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else { throw SalesError.invalid }
            result.portfolio[currency, default: 0] += amount
            if !parent.isEmpty {
                result.purchases[parent, default: [:]][currency, default: 0] += amount
            } else if !id.isEmpty {
                result.direct[id, default: [:]][currency, default: 0] += amount
            }
        }
        return result
    }

    private static func number(_ text: String) -> Decimal? {
        guard text.range(of: #"^-?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func gunzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw SalesError.invalid }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let status = buffer.withUnsafeMutableBufferPointer { target in
                    stream.next_out = target.baseAddress
                    stream.avail_out = uInt(target.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                output.append(contentsOf: buffer.prefix(buffer.count - Int(stream.avail_out)))
                if status == Z_STREAM_END { return output }
                guard status == Z_OK else { throw SalesError.invalid }
            }
        }
    }
}

nonisolated struct SalesYear: Sendable {
    var totals = SalesTotals()
    var latest: Date?
    var missing = false
}

actor SalesReportCache {
    private struct Key: Hashable { let account: String; let vendor: String; let period: SalesPeriod }
    private var reports: [Key: SalesTotals] = [:]
    private var unavailableUntil: [Key: Date] = [:]
    typealias Fetch = @Sendable (SalesPeriod) async throws -> SalesTotals?
    private var loading: [Key: Task<SalesTotals?, Error>] = [:]

    func year(_ year: Int, today: Date = Date(), account: String, vendor: String, retryUnavailable: Bool = false,
              fetch: @escaping Fetch) async throws -> SalesYear {
        var result = SalesYear()
        var periods = SalesPeriod.periods(year: year, today: today, annual: true)
        while !periods.isEmpty {
            try Task.checkCancellation()
            let period = periods.removeFirst()
            let key = Key(account: account, vendor: vendor, period: period)
            if let totals = try await report(key, retryUnavailable: retryUnavailable, fetch: fetch) {
                result.totals.include(totals)
                result.latest = period.end
            } else if period.frequency == "YEARLY",
                      year == SalesPeriod.calendar.component(.year, from: today) - 1 {
                periods = SalesPeriod.periods(year: year, today: today, annual: false)
            } else if period.frequency == "MONTHLY",
                      SalesPeriod.calendar.dateComponents([.day], from: period.end, to: today).day! < 32 {
                var day = period.start
                var days: [SalesPeriod] = []
                while day <= period.end {
                    days.append(SalesPeriod(frequency: "DAILY", start: day, end: day))
                    day = SalesPeriod.calendar.date(byAdding: .day, value: 1, to: day)!
                }
                periods.insert(contentsOf: days, at: 0)
            } else { result.missing = true }
        }
        return result
    }

    private func report(_ key: Key, retryUnavailable: Bool, fetch: @escaping Fetch) async throws -> SalesTotals? {
        if let cached = reports[key] { return cached }
        if !retryUnavailable, let expiry = unavailableUntil[key], expiry > Date() { return nil }
        if let task = loading[key] { return try await task.value }
        let task = Task { try await fetch(key.period) }
        loading[key] = task
        defer { loading[key] = nil }
        let value = try await task.value
        if value == nil { unavailableUntil[key] = Date().addingTimeInterval(300) }
        reports[key] = value
        return value
    }
}
