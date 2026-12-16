import Foundation
import Observation

/// Sales, ratings and reviews of the App Store account. Reports stay on this device.
@MainActor
@Observable
final class InsightsStore {
    private struct Saved: Codable {
        var vendorNumber = ""
        /// Rows by report period; published reports never change.
        var reports: [String: [SalesRow]] = [:]
    }

    private var saved: Saved
    private(set) var isLoadingSales = false
    private(set) var salesError: String?
    private(set) var reviews: [String: [CustomerReview]] = [:]
    private(set) var reviewErrors: [String: String] = [:]
    private(set) var ratings: [String: StoreRating] = [:]

    @ObservationIgnored var client: () -> AppStoreConnectClient? = { nil }
    /// Lets the number follow the account to the user's other devices.
    @ObservationIgnored var vendorNumberChanged: (String) -> Void = { _ in }
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var loads = 0

    init(directory: URL, transport: any HTTPTransport) {
        self.transport = transport
        fileURL = directory.appendingPathComponent("sales.json")
        saved = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Another key may belong to another account.
    func reset() {
        saved.reports = [:]
        salesError = nil
        reviews = [:]
        reviewErrors = [:]
        ratings = [:]
        save()
    }

    // MARK: - Sales

    var vendorNumber: String {
        get { saved.vendorNumber }
        set {
            let value = newValue.filter(\.isNumber)
            guard value != saved.vendorNumber else { return }
            saved.vendorNumber = value
            saved.reports = [:]
            salesError = nil
            save()
            vendorNumberChanged(value)
        }
    }

    /// The rows of a bar, from the reports fetched so far.
    func rows(_ bucket: SalesBucket) -> [SalesRow] {
        bucket.periods.flatMap(rows)
    }

    /// Whether the reports of a bar have arrived. Without them, no rows does not mean no sales.
    func hasReports(_ bucket: SalesBucket) -> Bool {
        bucket.periods.allSatisfy(hasReport)
    }

    private func hasReport(_ period: SalesPeriod) -> Bool {
        saved.reports[period.id] != nil || !period.fallback.isEmpty && period.fallback.allSatisfy(hasReport)
    }

    private func rows(_ period: SalesPeriod) -> [SalesRow] {
        saved.reports[period.id] ?? period.fallback.flatMap(rows)
    }

    func loadSales(_ buckets: [SalesBucket]) async {
        guard let client = client(), !vendorNumber.isEmpty else { return }
        loads += 1
        isLoadingSales = true
        defer {
            loads -= 1
            isLoadingSales = loads > 0
            save()
        }

        let vendor = vendorNumber
        var wanted = buckets.flatMap(\.periods).filter { saved.reports[$0.id] == nil }
        do {
            // A few at a time; the newest first, as they matter most.
            while !wanted.isEmpty {
                try Task.checkCancellation()
                let batch = Array(wanted.suffix(4))
                wanted.removeLast(batch.count)
                let results = try await withThrowingTaskGroup(of: (SalesPeriod, [SalesRow]?).self) { group in
                    for period in batch {
                        group.addTask { (period, try await client.salesReport(vendorNumber: vendor, period: period)) }
                    }
                    return try await group.reduce(into: []) { $0.append($1) }
                }
                guard vendor == vendorNumber else { return }
                for (period, rows) in results {
                    if let rows {
                        saved.reports[period.id] = rows
                    } else if !period.fallback.isEmpty {
                        wanted += period.fallback.filter { saved.reports[$0.id] == nil }
                    } else if Self.isSettled(period) {
                        saved.reports[period.id] = []
                    }
                }
            }
            salesError = nil
        } catch is CancellationError {
        } catch AppStoreConnectError.server(403, _) {
            salesError = "This key may not read sales reports. It needs the Admin, Finance or Sales role."
        } catch {
            if !Task.isCancelled { salesError = error.localizedDescription }
        }
    }

    /// A missing report this old means there were no sales.
    private static func isSettled(_ period: SalesPeriod) -> Bool {
        let limit = Date().addingTimeInterval(-10 * 86_400).formatted(.iso8601.year().month().day())
        let end: String
        switch period.frequency {
        case .daily: end = period.date
        case .monthly: end = period.date + "-31"
        case .yearly: end = period.date + "-12-31"
        }
        return end < limit
    }

    // MARK: - Ratings and reviews

    func loadReviews(_ appID: String) async {
        let region = Locale.current.region?.identifier.lowercased() ?? "us"
        var rating = try? await AppStoreConnectClient.rating(appID: appID, country: region, transport: transport)
        if rating == nil, region != "us" {
            rating = try? await AppStoreConnectClient.rating(appID: appID, country: "us", transport: transport)
        }
        if let rating { ratings[appID] = rating }

        guard let client = client() else { return }
        do {
            reviews[appID] = try await client.reviews(appID: appID)
            reviewErrors[appID] = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { reviewErrors[appID] = error.localizedDescription }
        }
    }

    func reply(_ text: String, to review: CustomerReview, appID: String) async throws {
        guard let client = client() else { return }
        let response = try await client.reply(to: review.id, body: text)
        update(review.id, appID: appID) { $0.response = response }
    }

    func deleteReply(of review: CustomerReview, appID: String) async throws {
        guard let client = client(), let response = review.response else { return }
        try await client.deleteReply(response.id)
        update(review.id, appID: appID) { $0.response = nil }
    }

    private func update(_ reviewID: String, appID: String, _ change: (inout CustomerReview) -> Void) {
        guard let index = reviews[appID]?.firstIndex(where: { $0.id == reviewID }) else { return }
        change(&reviews[appID]![index])
    }
}
