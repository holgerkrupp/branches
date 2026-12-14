import Foundation
import Observation

/// Owned by the main window so moving between the two report surfaces preserves selection.
@Observable @MainActor
final class ProceedsSelection {
    struct Request: Hashable {
        let year: Int
        let issuer: String?
        let key: String?
        let vendor: String
        let attempt: Int
    }

    enum Phase {
        case loading, ready(SalesYear), failed(String)
    }

    static var currentYear: Int { SalesPeriod.calendar.component(.year, from: Date()) }
    var year: Int
    private var active: Request?
    private var phase = Phase.loading

    init(today: Date = Date()) {
        year = SalesPeriod.calendar.component(.year, from: today)
    }

    func phase(for request: Request) -> Phase {
        active == request ? phase : .loading
    }

    func load(_ request: Request, fetch: () async throws -> SalesYear) async {
        active = request
        phase = .loading
        let next: Phase
        do {
            next = .ready(try await fetch())
        } catch {
            next = .failed(error.localizedDescription)
        }
        guard !Task.isCancelled, active == request, year == request.year else { return }
        phase = next
    }
}
