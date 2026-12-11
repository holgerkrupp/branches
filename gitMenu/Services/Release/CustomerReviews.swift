import Foundation

nonisolated public struct ReviewResponse: Hashable, Sendable, Identifiable {
    public let id: String
    public let body: String
    public let modified: Date?
    /// Apple publishes a reply after a short delay.
    public let isPending: Bool
}

nonisolated public struct CustomerReview: Hashable, Sendable, Identifiable {
    public let id: String
    public let rating: Int
    public let title: String
    public let body: String
    public let nickname: String
    public let created: Date?
    public let territory: String
    public var response: ReviewResponse?
}

/// The average and number of all ratings in one storefront.
nonisolated public struct StoreRating: Hashable, Sendable {
    public let average: Double
    public let count: Int
    public let country: String
}

private nonisolated struct ResponseResource: Decodable {
    struct Attributes: Decodable {
        let responseBody: String?
        let lastModifiedDate: String?
        let state: String?
    }
    let type: String
    let id: String
    let attributes: Attributes?

    var response: ReviewResponse {
        ReviewResponse(
            id: id,
            body: attributes?.responseBody ?? "",
            modified: attributes?.lastModifiedDate.flatMap { try? Date($0, strategy: .iso8601) },
            isPending: attributes?.state == "PENDING_PUBLISH"
        )
    }
}

nonisolated extension AppStoreConnectClient {
    /// Longest reply App Store Connect accepts.
    public static let maximumReplyLength = 5970

    /// Newest first.
    public func reviews(appID: String, maximumPages: Int = 5) async throws -> [CustomerReview] {
        struct Page: Decodable {
            struct Review: Decodable {
                struct Attributes: Decodable {
                    let rating: Int?
                    let title: String?
                    let body: String?
                    let reviewerNickname: String?
                    let createdDate: String?
                    let territory: String?
                }
                struct Identifier: Decodable { let id: String }
                struct Relationship: Decodable { let data: Identifier? }
                struct Relationships: Decodable { let response: Relationship? }
                let id: String
                let attributes: Attributes?
                let relationships: Relationships?
            }
            struct Links: Decodable { let next: String? }
            let data: [Review]
            let included: [ResponseResource]?
            let links: Links?
        }

        var next: URL? = url("/v1/apps/\(appID)/customerReviews", ["include": "response", "limit": "200", "sort": "-createdDate"])
        var result: [CustomerReview] = []
        var pages = 0
        while let current = next, pages < maximumPages {
            let page = try JSONDecoder().decode(Page.self, from: try await data(current))
            let responses = Dictionary((page.included ?? []).map { ($0.id, $0.response) }, uniquingKeysWith: { first, _ in first })
            result += page.data.map { review in
                CustomerReview(
                    id: review.id,
                    rating: review.attributes?.rating ?? 0,
                    title: review.attributes?.title ?? "",
                    body: review.attributes?.body ?? "",
                    nickname: review.attributes?.reviewerNickname ?? "",
                    created: review.attributes?.createdDate.flatMap { try? Date($0, strategy: .iso8601) },
                    territory: review.attributes?.territory ?? "",
                    response: review.relationships?.response?.data.flatMap { responses[$0.id] }
                )
            }
            next = page.links?.next.flatMap(URL.init(string:))
            pages += 1
        }
        return result
    }

    /// Publishes a reply on the App Store, replacing an existing one.
    public func reply(to reviewID: String, body: String) async throws -> ReviewResponse {
        struct Answer: Decodable { let data: ResponseResource }
        let payload: [String: Any] = ["data": [
            "type": "customerReviewResponses",
            "attributes": ["responseBody": body],
            "relationships": ["review": ["data": ["type": "customerReviews", "id": reviewID]]]
        ]]
        let result = try await data(url("/v1/customerReviewResponses", [:]), method: "POST", body: try JSONSerialization.data(withJSONObject: payload), accepted: [200, 201])
        return try JSONDecoder().decode(Answer.self, from: result).data.response
    }

    public func deleteReply(_ responseID: String) async throws {
        _ = try await data(url("/v1/customerReviewResponses/\(responseID)", [:]), method: "DELETE", accepted: [200, 204])
    }

    /// `nil` while Apple has no report for that period.
    public func salesReport(vendorNumber: String, period: SalesPeriod) async throws -> [SalesRow]? {
        let address = url("/v1/salesReports", [
            "filter[frequency]": period.frequency.rawValue,
            "filter[reportDate]": period.date,
            "filter[reportSubType]": "SUMMARY",
            "filter[reportType]": "SALES",
            "filter[vendorNumber]": vendorNumber
        ])
        do {
            let report = try await data(address, accept: "application/a-gzip")
            return SalesReport.rows(tsv: try SalesReport.text(from: report))
        } catch AppStoreConnectError.server(404, _) {
            return nil
        } catch AppStoreConnectError.server(410, _) {
            // Daily and monthly reports are only kept for a year.
            return nil
        } catch AppStoreConnectError.server(400, _) where period.frequency == .yearly {
            // Years from before the account existed.
            return nil
        }
    }

    /// App Store Connect has no overall rating; the public storefront lookup does.
    public static func rating(appID: String, country: String, transport: any HTTPTransport) async throws -> StoreRating? {
        struct Lookup: Decodable {
            struct Result: Decodable { let averageUserRating: Double?; let userRatingCount: Int? }
            let results: [Result]
        }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "id", value: appID), URLQueryItem(name: "country", value: country)]
        let (data, status) = try await transport.send(URLRequest(url: components.url!))
        guard status == 200, let found = try JSONDecoder().decode(Lookup.self, from: data).results.first,
              let average = found.averageUserRating, let count = found.userRatingCount, count > 0 else { return nil }
        return StoreRating(average: average, count: count, country: country)
    }
}
