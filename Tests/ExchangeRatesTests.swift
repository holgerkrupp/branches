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
