import Foundation

/// Today's rates, for estimating a total across the currencies of the sales reports.
nonisolated public struct ExchangeRates: Codable, Equatable, Sendable {
    /// Units of each currency per US dollar.
    public let rates: [String: Double]
    /// When the service published them.
    public let published: Date
    public let fetched: Date

    public init(rates: [String: Double], published: Date, fetched: Date = Date()) {
        self.rates = rates
        self.published = published
        self.fetched = fetched
    }

    /// The service asks to be credited where its rates are shown.
    public static let attributionURL = URL(string: "https://www.exchangerate-api.com")!

    public var isOutdated: Bool { fetched.timeIntervalSinceNow < -12 * 3600 }

    public func convert(_ amount: Double, from: String, to: String) -> Double? {
        if from == to { return amount }
        guard let source = rates[from], let target = rates[to], source > 0 else { return nil }
        return amount / source * target
    }

    /// The sum in `target`, and the currencies there is no rate for.
    public func total(_ amounts: [String: Double], in target: String) -> (total: Double, missing: [String]) {
        var sum = 0.0, missing: [String] = []
        for (currency, amount) in amounts {
            if let converted = convert(amount, from: currency, to: target) {
                sum += converted
            } else {
                missing.append(currency)
            }
        }
        return (sum, missing.sorted())
    }

    /// Nothing about the user or their sales is sent.
    public static func load(transport: any HTTPTransport) async throws -> ExchangeRates {
        struct Answer: Decodable {
            let result: String
            let time_last_update_unix: Double
            let rates: [String: Double]
        }
        let (data, status) = try await transport.send(URLRequest(url: URL(string: "https://open.er-api.com/v6/latest/USD")!))
        guard status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.result == "success" else {
            throw URLError(.badServerResponse)
        }
        return ExchangeRates(rates: answer.rates, published: Date(timeIntervalSince1970: answer.time_last_update_unix))
    }
}
