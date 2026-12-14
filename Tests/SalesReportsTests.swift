import Foundation
import XCTest
@testable import ReleaseServices

final class SalesReportsTests: XCTestCase {
    private let header = "Units\tDeveloper Proceeds\tCurrency of Proceeds\tApple Identifier\tSKU\tParent Identifier\tBegin Date\tEnd Date"

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        SalesPeriod.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testSignedUnitsAndParentSKUAcrossReportPeriods() throws {
        let days = SalesPeriod.periods(year: 2025, today: date(2025, 1, 3), annual: false)
        func report(_ rows: [String], _ day: SalesPeriod) throws -> SalesTotals {
            let stamp = SalesPeriod.stamp(day.start, report: true)
            let lines = rows.map { $0 + "\t" + stamp + "\t" + stamp }
            return try SalesTotals.parse(Data(([header] + lines).joined(separator: "\r\n").utf8), period: day)
        }
        var totals = try report(["3\t.10\tUSD\t42\tAPP-A\t", "-1\t.10\tUSD\t42\tAPP-A\t",
                                 "1\t1.20\tEUR\t55\tAPP-B\t"], days[0])
        totals.include(try report(["1\t.11\tUSD\t90\tIAP\tAPP-A", "2\t.13\tUSD\t91\tSUB\tAPP-A",
                                   "1\t.07\tUSD\t92\tOTHER\tUNKNOWN"], days[1]))
        XCTAssertEqual(totals.portfolio, ["USD": Decimal(string: "0.64")!, "EUR": Decimal(string: "1.20")!])
        for sku in [nil, "APP-A"] as [String?] {
            XCTAssertEqual(totals.amounts(appID: "42", sku: sku), ["USD": Decimal(string: "0.57")!])
        }
        XCTAssertEqual(totals.amounts(appID: "55", sku: nil), ["EUR": Decimal(string: "1.2")!])
        XCTAssertTrue(totals.amounts(appID: "unknown", sku: nil).isEmpty)
        XCTAssertThrowsError(try report(["1\t.11oops\tUSD\t42\tAPP-A\t"], days[0]))
    }

    func testCalendarAndDuplicateCoverage() throws {
        let jan1 = date(2026, 1, 1)
        XCTAssertTrue(SalesPeriod.periods(year: 2026, today: jan1, annual: true).isEmpty)
        let year = try XCTUnwrap(SalesPeriod.periods(year: 2025, today: jan1, annual: true).first)
        XCTAssertEqual(SalesPeriod.stamp(year.start), "2025-01-01")
        XCTAssertEqual(SalesPeriod.stamp(year.end), "2025-12-31")
        let periods = SalesPeriod.periods(year: 2026, today: date(2026, 3, 3), annual: true)
        XCTAssertEqual(periods.map(\.frequency), ["MONTHLY", "MONTHLY", "DAILY", "DAILY"])
        for (left, right) in zip(periods, periods.dropFirst()) {
            XCTAssertEqual(SalesPeriod.calendar.date(byAdding: .day, value: 1, to: left.end), right.start)
        }
        let overlapping = header + "\n1\t.10\tUSD\t42\tA\t\t01/01/2026\t01/31/2026"
        XCTAssertThrowsError(try SalesTotals.parse(Data(overlapping.utf8), period: periods[1]))
    }

    func testCoverageAndReuseBetweenScreens() async throws {
        let cache = SalesReportCache()
        let today = date(2026, 1, 4)
        let year = try await cache.year(2026, today: today, account: "a", vendor: "v") { period in
            SalesPeriod.stamp(period.end) == "2026-01-03" ? nil : SalesTotals()
        }
        XCTAssertTrue(year.missing)
        XCTAssertEqual(year.latest, date(2026, 1, 2))
        XCTAssertTrue(year.totals.portfolio.isEmpty)
        _ = try await cache.year(2026, today: today, account: "a", vendor: "v") { _ in
            XCTFail("Repeated account/period request")
            return nil
        }
        let old = try await cache.year(2021, today: today, account: "a", vendor: "v") { _ in nil }
        XCTAssertNil(old.latest)
        do {
            _ = try await cache.year(2021, today: today, account: "b", vendor: "v") { _ in throw SalesError.access }
            XCTFail("Reporting denial must remain visible")
        } catch SalesError.access {}
    }
}

extension SalesReportsTests {
    @MainActor
    func testChangingYearWhileReportIsLoading() async {
        let selection = ProceedsSelection(today: date(2026, 4, 1))
        XCTAssertEqual(selection.year, 2026)
        let current = ProceedsSelection.Request(year: 2026, issuer: "a", key: "k", vendor: "v", attempt: 0)
        let prior = ProceedsSelection.Request(year: 2025, issuer: "a", key: "k", vendor: "v", attempt: 0)
        var pending: CheckedContinuation<SalesYear, Never>?
        let first = Task {
            await selection.load(current) {
                await withCheckedContinuation { pending = $0 }
            }
        }
        while pending == nil { await Task.yield() }
        selection.year = 2025
        await selection.load(prior) { throw SalesError.access }
        pending?.resume(returning: SalesYear())
        await first.value
        guard case .failed(let message) = selection.phase(for: prior) else {
            return XCTFail("A late result replaced the selected year's reporting error")
        }
        XCTAssertEqual(message, SalesError.access.localizedDescription)
        guard case .loading = selection.phase(for: current) else { return XCTFail("Stale result displayed") }
    }
}

extension SalesReportsTests {
    func testGzippedYearlyReport() throws {
        let yearly = SalesPeriod.periods(year: 2025, today: date(2026, 1, 7), annual: true)[0]
        let bytes = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACAwvNyywp5nRJLUvNyS9ILVIIKMpPTk1NKeZ0Li0qSs1LrlTIT0MIOhYU5KQqeKak5pVkpmWmFnEGe4dyBiQCFZYgizqlpmfmKbgklqRyuualgBlchpx6hpacrqFBnCZGnI6cnAaG+kBkZGBkymlopG8MYQIAwQ6J/o4AAAA="))
        XCTAssertEqual(try SalesTotals.parse(bytes, period: yearly).portfolio, ["EUR": Decimal(string: "0.19")!])
        XCTAssertThrowsError(try SalesTotals.parse(bytes.dropLast(), period: yearly))
    }
}
