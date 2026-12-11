import XCTest
@testable import ReleaseServices

final class ExchangeRatesTests: XCTestCase {
    private let rates = ExchangeRates(rates: ["USD": 1, "EUR": 0.5, "JPY": 100], published: Date())

    func testTotalsInTheUsersCurrency() {
        XCTAssertEqual(rates.convert(10, from: "EUR", to: "USD"), 20)
        XCTAssertEqual(rates.convert(10, from: "EUR", to: "JPY"), 2000)
        let result = rates.total(["EUR": 10, "USD": 5, "JPY": 100, "XXX": 7], in: "EUR")
        XCTAssertEqual(result.total, 10 + 2.5 + 0.5, accuracy: 0.001)
        XCTAssertEqual(result.missing, ["XXX"])
        XCTAssertTrue(ExchangeRates(rates: [:], published: Date(), fetched: .distantPast).isOutdated)
    }
}

final class LifetimeSalesTests: XCTestCase {
    func testLifetimeReachesBackToTheFirstYearOfTheStore() {
        let now = Date(timeIntervalSince1970: 1_797_000_000) // December 2026
        let periods = SalesRange.lifetimeBuckets(now: now).flatMap(\.periods)
        XCTAssertEqual(periods.first?.date, "2008")
        XCTAssertEqual(periods.filter { $0.frequency == .yearly }.count, 18)
        XCTAssertEqual(periods.filter { $0.frequency == .monthly }.count, 11)
        XCTAssertEqual(SalesRange.all.buckets(now: now).count, 6)
    }
}
