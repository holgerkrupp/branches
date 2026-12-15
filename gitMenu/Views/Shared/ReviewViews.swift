import SwiftUI

/// Rating, unanswered reviews and the newest ones.
struct ReviewsSection: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    @State private var showsAll: ReviewFilter?
    @State private var replying: CustomerReview?

    private var insights: InsightsStore { releases.insights }

    var body: some View {
        let reviews = insights.reviews[app.id]
        let unanswered = reviews?.filter { $0.response == nil }.count ?? 0

        Section("Ratings & Reviews") {
            VStack(alignment: .leading, spacing: 6) {
                if let rating = insights.ratings[app.id] {
                    RatingSummary(rating: rating)
                }
                if let error = insights.reviewErrors[app.id] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if reviews == nil {
                    Text("Loading reviews…").foregroundStyle(.secondary)
                } else if reviews?.isEmpty == true {
                    Text("No written reviews yet.").foregroundStyle(.secondary)
                }
                if reviews?.isEmpty == false {
                    AdaptiveStack {
                        Button(unanswered == 0 ? "All Answered" : "\(unanswered) Unanswered") { showsAll = .unanswered }
                            .disabled(unanswered == 0)
                        Button("All Reviews") { showsAll = .all }
                    }
                }
            }
            .task(id: app.id) { await insights.loadReviews(app.id) }
            .sheet(item: $showsAll) { filter in
                ReviewsView(releases: releases, app: app, filter: filter)
            }
            .sheet(item: $replying) { review in
                ReplyView(releases: releases, appID: app.id, review: review)
            }

            ForEach((reviews ?? []).prefix(3)) { review in
                ReviewRow(review: review) { replying = review }
            }
        }
    }
}

private struct RatingSummary: View {
    let rating: StoreRating

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(rating.average.formatted(.number.precision(.fractionLength(1))))
                .font(.title2.weight(.semibold))
            StarsView(rating: Int(rating.average.rounded()))
            Text("\(rating.count) ratings, \(Locale.current.localizedString(forRegionCode: rating.country.uppercased()) ?? rating.country) store")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The stars for an overview, with the way to the reviews behind them.
struct RatingLine: View {
    let releases: ReleaseStore
    let appID: String
    let onShowReviews: () -> Void

    var body: some View {
        let insights = releases.insights
        let unanswered = insights.reviews[appID]?.filter { $0.response == nil }.count ?? 0

        HStack {
            if let rating = insights.ratings[appID] {
                RatingSummary(rating: rating)
            } else {
                Text(insights.reviews[appID] == nil && insights.reviewErrors[appID] == nil ? "Loading rating…" : "No rating yet")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(unanswered == 0 ? "Show Reviews" : "\(unanswered) Unanswered", action: onShowReviews)
        }
        .task(id: appID) { await insights.loadReviews(appID) }
    }
}

/// Every review of one app, as a view of its own.
struct ReviewsPage: View {
    let releases: ReleaseStore
    let app: AppStoreApp

    @State private var filter = ReviewFilter.all
    @State private var replying: CustomerReview?

    private var insights: InsightsStore { releases.insights }

    var body: some View {
        let loaded = insights.reviews[app.id]
        let reviews = (loaded ?? []).filter { filter == .all || $0.response == nil }

        SectionColumns {
            Section {
                if let rating = insights.ratings[app.id] {
                    RatingSummary(rating: rating)
                }
                Picker("Show", selection: $filter) {
                    ForEach(ReviewFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if let error = insights.reviewErrors[app.id] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if loaded == nil {
                    Text("Loading reviews…").foregroundStyle(.secondary)
                } else if reviews.isEmpty {
                    Text(filter == .all ? "No written reviews yet." : "Every review has a reply.").foregroundStyle(.secondary)
                }
            }
            ForEach(reviews) { review in
                Section {
                    ReviewRow(review: review) { replying = review }
                }
            }
        }
        .task(id: app.id) { await insights.loadReviews(app.id) }
        .sheet(item: $replying) { review in
            ReplyView(releases: releases, appID: app.id, review: review)
        }
    }
}

enum ReviewFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unanswered = "Unanswered"

    var id: String { rawValue }
}

struct StarsView: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: star <= rating ? "star.fill" : "star")
                    .foregroundStyle(star <= rating ? Color.orange : Color.secondary)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rating) of 5 stars")
    }
}

private struct ReviewRow: View {
    let review: CustomerReview
    let onReply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                StarsView(rating: review.rating)
                Text(review.title).fontWeight(.semibold).lineLimit(2)
            }
            Text(review.body).textSelection(.enabled)
            Text([review.nickname, Locale.current.localizedString(forRegionCode: review.territory) ?? review.territory,
                  review.created?.formatted(date: .abbreviated, time: .omitted) ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let response = review.response {
                VStack(alignment: .leading, spacing: 2) {
                    Text(response.isPending ? "Your reply — waiting to be published" : "Your reply")
                        .font(.caption.weight(.semibold))
                    Text(response.body).textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            Button(review.response == nil ? "Reply…" : "Edit Reply…", systemImage: "arrowshape.turn.up.left", action: onReply)
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 2)
    }
}

struct ReviewsView: View {
    let releases: ReleaseStore
    let app: AppStoreApp
    @State var filter: ReviewFilter

    @Environment(\.dismiss) private var dismiss
    @State private var replying: CustomerReview?

    var body: some View {
        let reviews = (releases.insights.reviews[app.id] ?? []).filter { filter == .all || $0.response == nil }

        NavigationStack {
            List {
                Picker("Show", selection: $filter) {
                    ForEach(ReviewFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if reviews.isEmpty {
                    Text(filter == .all ? "No reviews." : "Every review has a reply.").foregroundStyle(.secondary)
                }
                ForEach(reviews) { review in
                    ReviewRow(review: review) { replying = review }
                }
            }
            .navigationTitle("Reviews — \(app.name)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await releases.insights.loadReviews(app.id) } }
                }
            }
            .sheet(item: $replying) { review in
                ReplyView(releases: releases, appID: app.id, review: review)
            }
        }
        #if os(macOS)
        .frame(width: 620, height: 600)
        #endif
    }
}

/// Writes the public developer reply to one review.
private struct ReplyView: View {
    let releases: ReleaseStore
    let appID: String
    let review: CustomerReview

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var confirmsPublish = false
    @State private var confirmsDelete = false
    @State private var isSending = false
    @State private var errorMessage: String?

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("\(review.rating) of 5 stars — \(review.title)") {
                    Text(review.body).textSelection(.enabled)
                }
                Section("Your Public Reply") {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Reply")
                    Text("\(trimmed.count) of \(AppStoreConnectClient.maximumReplyLength) characters")
                        .font(.caption)
                        .foregroundStyle(trimmed.count > AppStoreConnectClient.maximumReplyLength ? .red : .secondary)
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                if review.response != nil {
                    Button("Delete Reply", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                        .disabled(isSending)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Reply")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Publish…") { confirmsPublish = true }
                        .disabled(isSending || trimmed.isEmpty || trimmed == review.response?.body
                                  || trimmed.count > AppStoreConnectClient.maximumReplyLength)
                }
            }
            .confirmationDialog("Publish this reply on the App Store?", isPresented: $confirmsPublish, titleVisibility: .visible) {
                Button("Publish Reply") {
                    send { try await releases.insights.reply(trimmed, to: review, appID: appID) }
                }
            } message: {
                Text("Everyone can read it under \(review.nickname.isEmpty ? "this" : "\(review.nickname)’s") review.")
            }
            .confirmationDialog("Delete your reply from the App Store?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete Reply", role: .destructive) {
                    send { try await releases.insights.deleteReply(of: review, appID: appID) }
                }
            }
        }
        .interactiveDismissDisabled(isSending)
        #if os(macOS)
        .frame(width: 520, height: 480)
        #endif
        .onAppear { text = review.response?.body ?? "" }
    }

    private func send(_ action: @escaping () async throws -> Void) {
        isSending = true
        errorMessage = nil
        Task {
            do {
                try await action()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }
}
