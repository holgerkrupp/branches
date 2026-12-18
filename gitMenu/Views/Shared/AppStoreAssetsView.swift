import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// Leads to the store assets of one app: a tab of the window where there is one,
/// otherwise a pushed page. Meant to sit in a Form row.
struct StoreAssetsLink: View {
    let releases: ReleaseStore
    let appID: String
    let appName: String
    var repository: Repository?
    var show: (() -> Void)?

    var body: some View {
        Group {
            if let show {
                Button("Store Assets", systemImage: "photo.on.rectangle.angled", action: show)
            } else {
                NavigationLink {
                    AppStoreAssetsPage(releases: releases, appID: appID, appName: appName, repository: repository)
                        .navigationTitle("Store Assets")
                } label: {
                    Label("Store Assets", systemImage: "photo.on.rectangle.angled")
                }
            }
        }
        .disabled(!releases.hasAppStoreCredentials)
    }
}

private struct LocalizationAssets: Identifiable {
    let localization: AppStoreVersionLocalization
    /// `nil` when App Store Connect could not be asked; `error` says why.
    let placed: [PlacedAsset]?
    let error: String?

    var id: String { localization.id }
    var name: String { Locale.current.localizedString(forIdentifier: localization.locale) ?? localization.locale }
}

/// Which screenshots and images an app's product page still lacks, with templates
/// to make them and an upload to the Asset Library.
struct AppStoreAssetsPage: View {
    let releases: ReleaseStore
    let appID: String
    let appName: String
    var repository: Repository?

    @Environment(\.openURL) private var openURL
    @State private var versions: [AppStorePlatform: [AppStoreVersion]] = [:]
    @State private var platform = AppStorePlatform.iOS
    @State private var versionID = ""
    @State private var rows: [LocalizationAssets] = []
    @State private var library: [LibraryAsset]?
    @State private var libraryError: String?
    @State private var projectLanguages: Set<String> = []
    @State private var includesIPad = true
    @State private var isLoadingApp = true
    @State private var isLoadingVersion = false
    @State private var errorMessage: String?
    @State private var reloads = 0

    private var kinds: [StoreAssetKind] {
        StoreAssetKind.kinds(for: platform, includesIPad: includesIPad)
    }

    var body: some View {
        SectionColumns {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Button("Try Again", systemImage: "arrow.clockwise") { reloads += 1 }
                }
                .containerValue(\.spansColumns, true)
            }
            if isLoadingApp {
                Section { ProgressView("Loading from App Store Connect…") }
                    .containerValue(\.spansColumns, true)
            } else if versions.isEmpty {
                if errorMessage == nil {
                    Section {
                        Text("This app has no App Store version yet. You can already create and upload images.")
                            .foregroundStyle(.secondary)
                    }
                    .containerValue(\.spansColumns, true)
                }
            } else {
                target
                    .containerValue(\.spansColumns, true)
                current
                    .containerValue(\.spansColumns, true)
            }

            if !isLoadingApp {
                AssetReviewSection(
                    releases: releases, appID: appID, appName: appName, platform: platform,
                    hasLiveVersion: versions[platform]?.contains(where: \.isLive) ?? false,
                    library: library, loadError: libraryError
                ) { reloads += 1 }
                    .containerValue(\.spansColumns, true)

                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 420), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                        ForEach([StoreAssetKind.header, .search, .universal]) { kind in
                            AssetTemplateCard(kind: kind, libraryCount: libraryCount(kind))
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Header & Search Templates")
                } footer: {
                    Text("For iPhone and iPad product pages on iOS 27 and later. Keep important artwork inside the blue safe area, and hide that layer before you export. The universal image works for both the header and search.")
                }
                .containerValue(\.spansColumns, true)

                Section {
                    ForEach(kinds.filter(\.isScreenshot)) { kind in
                        AssetTemplateRow(kind: kind, libraryCount: libraryCount(kind))
                    }
                } header: {
                    Text("Screenshot Templates")
                }

                AssetUploadSection(releases: releases, appID: appID, appName: appName) { reloads += 1 }

                if let repository {
                    ForEach(releases.channels(for: repository).compactMap(\.playPackage), id: \.self) { package in
                        PlayAssetsSection(releases: releases, package: package)
                            .containerValue(\.spansColumns, true)
                    }
                }

                if !versions.isEmpty { languages }

                Section {
                    Button("Open App Store Connect", systemImage: "safari") {
                        if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(appID)/distribution") { openURL(url) }
                    }
                    Link(destination: URL(string: "https://developer.apple.com/app-store/asset-best-practices/")!) {
                        Label("Apple’s Asset Best Practices", systemImage: "book")
                    }
                }
            }
        }
        .task(id: reloads) { await loadApp() }
        .task(id: "\(versionID)|\(reloads)|\(isLoadingApp)") { await loadVersion() }
    }

    private func libraryCount(_ kind: StoreAssetKind) -> Int? {
        library.map { assets in assets.count { asset in asset.isUsable && asset.size.map(kind.accepts) == true } }
    }

    private var target: some View {
        Section("Product Page") {
            if versions.count > 1 {
                LabeledContent("Platform") {
                    Picker("Platform", selection: Binding(get: { platform }, set: { select($0) })) {
                        ForEach(AppStorePlatform.allCases.filter { versions[$0] != nil }) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            LabeledContent("Version") {
                Picker("Version", selection: $versionID) {
                    ForEach(versions[platform] ?? [], id: \.id) { version in
                        Text("\(version.versionString) · \(version.stateTitle)").tag(version.id ?? "")
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if platform == .iOS {
                LabeledContent("App runs on iPad") {
                    Toggle("App runs on iPad", isOn: $includesIPad)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    @ViewBuilder
    private var languages: some View {
        let missing = StoreLanguages.missing(project: projectLanguages, store: rows.map(\.localization.locale))
        if !rows.isEmpty, !missing.isEmpty {
            Section {
                ForEach(missing, id: \.self) { language in
                    Label(Locale.current.localizedString(forIdentifier: language) ?? language, systemImage: "globe")
                }
            } header: {
                Text("Languages without a product page")
            } footer: {
                Text("The Xcode project lists these languages, but this version has no App Store localization for them.")
            }
        }
    }

    @ViewBuilder
    private var current: some View {
        Section {
            if isLoadingVersion {
                ProgressView("Checking each language…")
            } else {
                summary
                ForEach(rows) { row in
                    LocalizationAssetsRow(row: row, kinds: kinds, startsExpanded: row.id == rows.first?.id)
                }
            }
        } header: {
            Text(selectedVersion?.isLive == false ? "Images in This Version" : "On the App Store")
        } footer: {
            if platform == .iOS {
                Text("Only the large iPhone and iPad sizes are required; the App Store scales them for smaller devices. iPhone Duo screenshots become required in April 2027 for apps built with the iOS 27.1 SDK. Header and search images are optional.")
            }
        }
    }

    private var summary: some View {
        let required = kinds.filter { $0.need == .required }
        let count = rows.reduce(0) { total, row in
            guard let placed = row.placed else { return total }
            return total + required.count { kind in !placed.contains { $0.fills(kind) } }
        }
        let unread = rows.count { $0.placed == nil }
        return Group {
            if count > 0 {
                Label(count == 1 ? "1 required screenshot set is missing" : "\(count) required screenshot sets are missing", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            } else if unread > 0 || rows.isEmpty {
                Label(rows.isEmpty ? "This version has no languages to check" : "Not every language could be checked", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Label("All required screenshots are in place", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
    }

    private var selectedVersion: AppStoreVersion? {
        versions[platform]?.first { $0.id == versionID }
    }

    private func select(_ new: AppStorePlatform) {
        platform = new
        versionID = defaultVersionID(versions[new])
    }

    /// What people see now, or the newest version of an app that isn't out yet.
    private func defaultVersionID(_ versions: [AppStoreVersion]?) -> String {
        (versions?.first(where: \.isLive) ?? versions?.first)?.id ?? ""
    }

    private func loadApp() async {
        guard let client = releases.releaseClient() else {
            errorMessage = "Add an App Store Connect API key in Settings first."
            isLoadingApp = false
            return
        }
        errorMessage = nil
        async let images = Self.loadLibrary(client, appID: appID)
        if let repository, projectLanguages.isEmpty {
            let traits = await releases.xcodeTraits(for: repository)
            projectLanguages = traits.languages
            if let runsOnIPad = traits.runsOnIPad { includesIPad = runsOnIPad }
        }
        do {
            let loaded = try await client.versions(appID: appID)
            versions = loaded
            if versions[platform] == nil, let first = AppStorePlatform.allCases.first(where: { loaded[$0] != nil }) {
                platform = first
            }
            if !(versions[platform] ?? []).contains(where: { $0.id == versionID }) {
                versionID = defaultVersionID(versions[platform])
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        switch await images {
        case let .success(assets):
            library = assets
            libraryError = nil
        case let .failure(error):
            libraryError = error.localizedDescription
        }
        isLoadingApp = false
    }

    nonisolated private static func loadLibrary(_ client: AppStoreConnectClient, appID: String) async -> Result<[LibraryAsset], any Error> {
        do { return .success(try await client.assetLibraryImages(appID: appID)) } catch { return .failure(error) }
    }

    private func loadVersion() async {
        guard !isLoadingApp, !versionID.isEmpty, let client = releases.releaseClient() else { return }
        isLoadingVersion = true
        rows = []
        do {
            let localizations = try await client.localizations(versionID: versionID)
            var loaded: [LocalizationAssets] = []
            // A few at a time: apps can have dozens of languages.
            for start in stride(from: 0, to: localizations.count, by: 4) {
                let batch = localizations[start..<min(start + 4, localizations.count)]
                loaded += await withTaskGroup(of: LocalizationAssets.self) { group in
                    for localization in batch {
                        group.addTask {
                            do {
                                return LocalizationAssets(localization: localization, placed: try await client.placedAssets(localizationID: localization.id), error: nil)
                            } catch {
                                return LocalizationAssets(localization: localization, placed: nil, error: error.localizedDescription)
                            }
                        }
                    }
                    return await group.reduce(into: []) { $0.append($1) }
                }
                try Task.checkCancellation()
            }
            rows = loaded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
        isLoadingVersion = false
    }
}

private struct LocalizationAssetsRow: View {
    let row: LocalizationAssets
    let kinds: [StoreAssetKind]

    @State private var isExpanded: Bool

    init(row: LocalizationAssets, kinds: [StoreAssetKind], startsExpanded: Bool) {
        self.row = row
        self.kinds = kinds
        // Languages that need attention start open.
        let placed = row.placed
        _isExpanded = State(initialValue: startsExpanded || placed.map { assets in
            kinds.contains { kind in kind.need == .required && !assets.contains { $0.fills(kind) } }
        } ?? true)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            if let placed = row.placed {
                ForEach(kinds) { kind in
                    let assets = placed.filter { $0.fills(kind) }
                    AssetStatusRow(kind: kind, count: assets.count)
                    AssetThumbnails(assets: assets)
                }
                let others = placed.filter { asset in asset.placementType == "APP_SCREENSHOT" && !kinds.contains { asset.fills($0) } }
                if !others.isEmpty {
                    LabeledContent("Other screenshots", value: others.count == 1 ? "1 image" : "\(others.count) images")
                    AssetThumbnails(assets: others)
                }
            } else if let error = row.error {
                Text(error).foregroundStyle(.secondary)
            }
        } label: {
            Button {
                withAnimation { isExpanded.toggle() }
            } label: {
                LabeledContent(row.name) { status }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let placed = row.placed {
            let missing = kinds.filter { kind in kind.need == .required && !placed.contains { $0.fills(kind) } }.count
            if missing > 0 {
                Label("\(missing) missing", systemImage: "xmark.circle.fill").foregroundStyle(.red)
            } else {
                Label("Complete", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
        } else {
            Label("Not checked", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }
}

private struct AssetStatusRow: View {
    let kind: StoreAssetKind
    let count: Int

    var body: some View {
        LabeledContent {
            if count > 0 {
                Text(kind.isScreenshot ? (count == 1 ? "1 image" : "\(count) images") : "Added")
            } else {
                switch kind.need {
                case .required: Text("Missing").foregroundStyle(.red)
                case .upcoming: Text("Required from April 2027").foregroundStyle(.orange)
                case .optional: Text("Not added (optional)")
                }
            }
        } label: {
            Label {
                Text(kind.title)
            } icon: {
                Image(systemName: symbol.name).foregroundStyle(symbol.tint)
            }
        }
    }

    private var symbol: (name: String, tint: Color) {
        if count > 0 { return ("checkmark.circle.fill", .green) }
        switch kind.need {
        case .required: return ("xmark.circle.fill", .red)
        case .upcoming: return ("clock", .orange)
        case .optional: return ("circle.dashed", .secondary)
        }
    }
}

private struct AssetThumbnails: View {
    let assets: [PlacedAsset]

    var body: some View {
        // One picture can be placed for several devices.
        var seen: Set<String> = []
        let pictures = assets.filter { asset in asset.templateURL.map { seen.insert($0).inserted } ?? false }
        if !pictures.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(pictures.enumerated(), id: \.offset) { index, asset in
                        AssetThumbnail(asset: asset, number: index + 1)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct AssetThumbnail: View {
    let asset: PlacedAsset
    let number: Int

    var body: some View {
        if let size = asset.size, let url = asset.imageURL(maxPixels: 640), let full = asset.imageURL(maxPixels: .max) {
            let ratio = CGFloat(size.width) / CGFloat(size.height)
            let height: CGFloat = ratio < 1 ? 200 : 140
            Link(destination: full) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFit()
                    case .failure:
                        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                    default:
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: height * ratio, height: height)
                .background(.quaternary)
                .clipShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Image \(number), \(size.width) by \(size.height) pixels")
            .accessibilityHint("Opens the full-size image")
        }
    }
}

// MARK: - Templates

private struct AssetTemplateFile: Transferable {
    let kind: StoreAssetKind
    let landscape: Bool

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: AssetTemplateDocument.type) { template in
            let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: AssetTemplate.fileName(for: template.kind, landscape: template.landscape))
            try AssetTemplate.photoshopData(for: template.kind, landscape: template.landscape).write(to: url)
            return SentTransferredFile(url)
        }
    }
}

private struct AssetTemplateDocument: FileDocument {
    nonisolated static let type = UTType("com.adobe.photoshop-image") ?? .image
    nonisolated static var readableContentTypes: [UTType] { [type] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct AssetTemplateRow: View {
    let kind: StoreAssetKind
    let libraryCount: Int?

    var body: some View {
        LabeledContent {
            AssetTemplateMenu(kind: kind)
        } label: {
            Text(kind.title)
            Text(assetTemplateDetail(kind, libraryCount: libraryCount))
        }
    }
}

/// A picture of the template: the canvas with its safe area.
private struct AssetTemplateCard: View {
    let kind: StoreAssetKind
    let libraryCount: Int?

    var body: some View {
        let size = kind.templateSize
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, canvas in
                let scale = canvas.width / CGFloat(size.width)
                context.fill(Path(CGRect(origin: .zero, size: canvas)), with: .color(Color(red: 236 / 255, green: 236 / 255, blue: 240 / 255)))
                if let safe = kind.safeArea {
                    let area = CGRect(x: CGFloat(safe.x) * scale, y: CGFloat(safe.y) * scale, width: CGFloat(safe.size.width) * scale, height: CGFloat(safe.size.height) * scale)
                    context.fill(Path(area), with: .color(Color(red: 10 / 255, green: 132 / 255, blue: 1).opacity(70 / 255)))
                }
            }
            .aspectRatio(CGFloat(size.width) / CGFloat(size.height), contentMode: .fit)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(assetTemplateDetail(kind, libraryCount: libraryCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            AssetTemplateMenu(kind: kind)
        }
    }
}

private func assetTemplateDetail(_ kind: StoreAssetKind, libraryCount: Int?) -> String {
    let size = kind.templateSize
    var text = "\(size.width) × \(size.height) px"
    if let libraryCount, libraryCount > 0 { text += " · \(libraryCount) in Asset Library" }
    return text
}

private struct AssetTemplateMenu: View {
    let kind: StoreAssetKind

    @State private var exported: AssetTemplateDocument?
    @State private var exportsLandscape = false
    @State private var isExporting = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading) {
            Menu("Create") {
                if kind.canRotate {
                    Section("Portrait") { actions(landscape: false) }
                    Section("Landscape") { actions(landscape: true) }
                } else {
                    actions(landscape: false)
                }
                if let link = appleTemplate {
                    Divider()
                    Link("Download Apple’s Pixelmator Template", destination: link)
                }
            }
            .fixedSize()
            .accessibilityLabel("Create \(kind.title)")
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exported,
            contentType: AssetTemplateDocument.type,
            defaultFilename: AssetTemplate.fileName(for: kind, landscape: exportsLandscape)
        ) { result in
            exported = nil
            if case let .failure(error) = result { errorMessage = error.localizedDescription }
        }
    }

    private var appleTemplate: URL? {
        let id: String? = switch kind {
        case .header: "pixelmator-product-page-header-template"
        case .search: "pixelmator-search-results-template"
        case .universal: "pixelmator-universal-asset-template"
        default: nil
        }
        return id.flatMap { URL(string: "https://developer.apple.com/go/?id=\($0)") }
    }

    @ViewBuilder
    private func actions(landscape: Bool) -> some View {
        #if os(macOS)
        ForEach(Self.editors, id: \.self) { app in
            Button("Open in \(Self.name(of: app))…") { open(in: app, landscape: landscape) }
        }
        #else
        ShareLink(item: AssetTemplateFile(kind: kind, landscape: landscape), preview: SharePreview(AssetTemplate.fileName(for: kind, landscape: landscape))) {
            Label("Open in Another App…", systemImage: "square.and.arrow.up")
        }
        #endif
        Button(saveTitle, systemImage: "square.and.arrow.down") {
            errorMessage = nil
            exportsLandscape = landscape
            exported = AssetTemplateDocument(data: AssetTemplate.photoshopData(for: kind, landscape: landscape))
            isExporting = true
        }
    }

    private var saveTitle: String {
        #if os(macOS)
        "Save Template…"
        #else
        "Save to Files…"
        #endif
    }

    #if os(macOS)
    /// Installed apps that open Photoshop files, Pixelmator first.
    private static var editors: [URL] {
        var seen: Set<String> = []
        return NSWorkspace.shared.urlsForApplications(toOpen: AssetTemplateDocument.type)
            .filter { seen.insert(name(of: $0)).inserted }
            .sorted { first, second in
                let a = name(of: first), b = name(of: second)
                let preferred = (a.contains("Pixelmator"), b.contains("Pixelmator"))
                if preferred.0 != preferred.1 { return preferred.0 }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
    }

    private static func name(of app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path(percentEncoded: false))
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// The template is saved where the user wants to keep working on it, then opened.
    private func open(in app: URL, landscape: Bool) {
        errorMessage = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [AssetTemplateDocument.type]
        panel.nameFieldStringValue = AssetTemplate.fileName(for: kind, landscape: landscape)
        panel.prompt = "Save and Open"
        panel.message = "Choose where to keep the template. It opens in \(Self.name(of: app))."
        Task {
            guard await panel.begin() == .OK, let url = panel.url else { return }
            do {
                try AssetTemplate.photoshopData(for: kind, landscape: landscape).write(to: url, options: .atomic)
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    #endif
}

// MARK: - Review

/// Asset Library images that have not passed App Review, and sending them there.
private struct AssetReviewSection: View {
    let releases: ReleaseStore
    let appID: String
    let appName: String
    let platform: AppStorePlatform
    let hasLiveVersion: Bool
    let library: [LibraryAsset]?
    let loadError: String?
    let onSubmitted: () -> Void

    @State private var selection: Set<String> = []
    @State private var confirms = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        let unreviewed = (library ?? []).filter(\.isUnreviewed)
        let submittable = unreviewed.filter(\.canSubmit)
        let selected = submittable.filter { selection.contains($0.id) }
        Section {
            if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else if unreviewed.isEmpty {
                Text("No images are waiting for review.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    ForEach(unreviewed) { asset in
                        AssetReviewTile(asset: asset, isSelected: selection.contains(asset.id)) {
                            selection.formSymmetricDifference([asset.id])
                        }
                        .disabled(isSubmitting)
                    }
                }
                .padding(.vertical, 4)
                if isSubmitting {
                    ProgressView("Submitting for review…")
                } else if !submittable.isEmpty {
                    HStack {
                        Button(selected.count == submittable.count ? "Deselect All" : "Select All") {
                            selection = selected.count == submittable.count ? [] : Set(submittable.map(\.id))
                        }
                        Spacer(minLength: 0)
                        Button(selected.isEmpty ? "Submit for Review…" : "Submit \(selected.count) for Review…", systemImage: "paperplane") {
                            confirms = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty)
                    }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("Not Reviewed Yet")
        } footer: {
            Text("Images in the Asset Library that App Review has not approved. You can submit them without a new app version once the app has an approved version. Images already assigned to a version that is in review go with that version.")
        }
        .confirmationDialog(
            selected.count == 1 ? "Submit 1 image for review?" : "Submit \(selected.count) images for review?",
            isPresented: $confirms,
            titleVisibility: .visible
        ) {
            Button("Submit for Review") {
                let ids = selected.map(\.id)
                Task { await submit(ids) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(selected.map(\.name).joined(separator: "\n"))\n\nThis sends them to Apple’s App Review for \(appName), to be reviewed with the latest \(platform.title) version.\(hasLiveVersion ? "" : " This platform has no approved version yet, so App Store Connect may require you to submit them together with the first version.")")
        }
    }

    private func submit(_ ids: [String]) async {
        guard let client = releases.releaseClient() else {
            errorMessage = "Add an App Store Connect API key in Settings first."
            return
        }
        errorMessage = nil
        isSubmitting = true
        do {
            try await client.submitAssetLibraryImagesForReview(appID: appID, platform: platform, imageIDs: ids)
            selection = []
            onSubmitted()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSubmitting = false
    }
}

private struct AssetReviewTile: View {
    let asset: LibraryAsset
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(.quaternary)
                if let url = asset.picture.imageURL(maxPixels: 480) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(height: 140)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isSelected ? 2 : 1))
            .accessibilityHidden(true)

            Text(asset.name).font(.callout).lineLimit(2)
            Text(asset.stateTitle)
                .font(.caption)
                .foregroundStyle(asset.state == "REJECTED" || asset.state == "FAILED" ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            if asset.canSubmit {
                Button(isSelected ? "Selected" : "Select", systemImage: isSelected ? "checkmark.circle.fill" : "circle", action: toggle)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Select \(asset.name) for review")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            if let full = asset.picture.imageURL(maxPixels: .max) {
                Link("View Full Size", destination: full).font(.caption)
            }
        }
    }
}

// MARK: - Upload

private struct AssetUploadSection: View {
    let releases: ReleaseStore
    let appID: String
    let appName: String
    let onUploaded: () -> Void

    @State private var isPicking = false
    @State private var pending: [AssetUploadFile] = []
    @State private var confirms = false
    @State private var progress: String?
    @State private var results: [String] = []
    @State private var problems: [String] = []

    var body: some View {
        Section {
            if let progress {
                ProgressView(progress)
            } else {
                Button("Upload to Asset Library…", systemImage: "square.and.arrow.up.on.square") { isPicking = true }
                    .fileImporter(isPresented: $isPicking, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                        read(result)
                    }
            }
            ForEach(results.enumerated(), id: \.offset) { _, text in
                Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            ForEach(problems.enumerated(), id: \.offset) { _, text in
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("Upload")
        } footer: {
            Text("Choose finished PNG or JPEG files. Their type is recognized by their pixel size, and an alpha channel is removed automatically. They are added to the app’s Asset Library only; you place them on the product page and submit them for review in App Store Connect.")
        }
        .confirmationDialog(
            pending.count == 1 ? "Upload 1 image to \(appName)?" : "Upload \(pending.count) images to \(appName)?",
            isPresented: $confirms,
            titleVisibility: .visible
        ) {
            Button("Upload") {
                let files = pending
                pending = []
                Task { await upload(files) }
            }
            Button("Cancel", role: .cancel) { pending = [] }
        } message: {
            Text(pending.map { "\($0.fileName): \($0.title), \($0.size.width) × \($0.size.height)" + ($0.filledTransparency ? " (transparent areas will be white)" : "") }.joined(separator: "\n"))
        }
    }

    private func read(_ result: Result<[URL], any Error>) {
        results = []
        problems = []
        let urls: [URL]
        do {
            urls = try result.get()
        } catch {
            problems = [error.localizedDescription]
            return
        }
        progress = "Checking files…"
        Task {
            let checked = await Self.check(urls)
            progress = nil
            pending = checked.files
            problems = checked.problems
            confirms = !pending.isEmpty
        }
    }

    @concurrent
    nonisolated private static func check(_ urls: [URL]) async -> (files: [AssetUploadFile], problems: [String]) {
        var files: [AssetUploadFile] = []
        var problems: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                files.append(try AssetUploadFile(fileName: url.lastPathComponent, contents: Data(contentsOf: url)))
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        return (files, problems)
    }

    private func upload(_ files: [AssetUploadFile]) async {
        guard let client = releases.releaseClient() else {
            problems = ["Add an App Store Connect API key in Settings first."]
            return
        }
        for (index, file) in files.enumerated() {
            progress = files.count == 1 ? "Uploading \(file.fileName)…" : "Uploading \(index + 1) of \(files.count): \(file.fileName)…"
            do {
                let state = try await client.uploadAssetLibraryImage(appID: appID, fileName: file.fileName, contents: file.contents, isScreenshot: file.isScreenshot)
                let processing = state == "UPLOAD_COMPLETE" || state == "AWAITING_UPLOAD"
                results.append(processing
                    ? "\(file.fileName) was uploaded and is still being processed."
                    : "\(file.fileName) is in the Asset Library.")
            } catch is CancellationError {
                break
            } catch {
                problems.append("\(file.fileName): \(error.localizedDescription)")
            }
        }
        progress = nil
        if !results.isEmpty { onUploaded() }
    }
}


// MARK: - Google Play

/// The graphics of an app's Google Play listing. Reading them opens a temporary edit
/// in Google Play, so it only happens when asked for.
private struct PlayAssetsSection: View {
    let releases: ReleaseStore
    let package: String

    @Environment(\.openURL) private var openURL
    @State private var listings: [PlayListingAssets]?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if releases.googlePlayAccount == nil {
                Text("Add a Google Play service account in Settings to see this listing.").foregroundStyle(.secondary)
            } else if let listings {
                if listings.isEmpty {
                    Text("This app has no store listing in Google Play yet.").foregroundStyle(.secondary)
                }
                ForEach(listings) { listing in
                    PlayListingRow(releases: releases, package: package, listing: listing) { Task { await load() } }
                }
            } else if isLoading {
                ProgressView("Loading from Google Play…")
            } else {
                Button("Show Google Play Graphics", systemImage: "photo.on.rectangle.angled") {
                    Task { await load() }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            Button("Open Play Console", systemImage: "safari") {
                if let url = URL(string: "https://play.google.com/console") { openURL(url) }
            }
            ForEach(PlayImageType.allCases) { type in
                LabeledContent(type.title) {
                    Text(type.requirement).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Google Play — \(package)")
        } footer: {
            Text("Reading the graphics opens a temporary edit in Google Play and discards it again; nothing is changed. Uploading puts the images in the live store listing; Google may review the change.")
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            listings = try await releases.playListingAssets(package: package)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

private struct PlayListingRow: View {
    let releases: ReleaseStore
    let package: String
    let listing: PlayListingAssets
    let onChanged: () -> Void
    @State private var isExpanded = true

    private var name: String { Locale.current.localizedString(forIdentifier: listing.language) ?? listing.language }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(PlayImageType.allCases) { type in
                let images = listing.images[type] ?? []
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent {
                        if images.isEmpty && type.isRequired {
                            Text("Missing").foregroundStyle(.orange)
                        } else {
                            Text(images.count, format: .number)
                        }
                    } label: {
                        Label(type.title, systemImage: images.isEmpty && type.isRequired ? "exclamationmark.circle" : "checkmark.circle")
                    }
                    PlayTypeUpload(releases: releases, package: package, language: listing.language, languageName: name, type: type, existing: images.count, onUploaded: onChanged)
                    if !images.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(images) { image in
                                    AsyncImage(url: image.thumbnail(width: 480)) { loaded in
                                        loaded.resizable().scaledToFit()
                                    } placeholder: {
                                        ProgressView().controlSize(.small)
                                    }
                                    .frame(height: type == .icon ? 64 : 140)
                                    .clipShape(.rect(cornerRadius: 6))
                                    .accessibilityHidden(true)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
        } label: {
            LabeledContent(name) {
                if listing.missing.isEmpty {
                    Label("Complete", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("\(listing.missing.count) missing").foregroundStyle(.orange)
                }
            }
        }
    }
}

/// Picks, checks and uploads images of one type to one language of a Google Play listing.
private struct PlayTypeUpload: View {
    let releases: ReleaseStore
    let package: String
    let language: String
    let languageName: String
    let type: PlayImageType
    let existing: Int
    let onUploaded: () -> Void

    @State private var isPicking = false
    @State private var pending: [PlayUploadFile] = []
    @State private var confirms = false
    @State private var isWorking = false
    @State private var message: String?
    @State private var failed = false

    private var limit: Int { type.templateSize == nil ? 8 : 1 }

    var body: some View {
        HStack {
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                Button("Upload…", systemImage: "square.and.arrow.up") { isPicking = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fileImporter(isPresented: $isPicking, allowedContentTypes: [.image], allowsMultipleSelection: limit > 1) { read($0) }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(failed ? AnyShapeStyle(.red) : AnyShapeStyle(.green))
            }
        }
        .confirmationDialog(
            "Upload to the \(languageName) listing of \(package)?",
            isPresented: $confirms,
            titleVisibility: .visible
        ) {
            if limit == 1 {
                Button("Replace \(type.title)") { Task { await upload(replacing: true) } }
            } else {
                if existing + pending.count <= limit {
                    Button("Add to Existing") { Task { await upload(replacing: false) } }
                }
                Button("Replace Existing", role: existing > 0 ? .destructive : nil) { Task { await upload(replacing: true) } }
            }
            Button("Cancel", role: .cancel) { pending = [] }
        } message: {
            Text("\(pending.map { "\($0.fileName): \($0.size.width) × \($0.size.height)" + ($0.filledTransparency ? " (transparent areas will be white)" : "") }.joined(separator: "\n"))\n\nThis changes the live store listing right away; Google may review it.")
        }
    }

    private func read(_ result: Result<[URL], any Error>) {
        message = nil
        failed = false
        guard let urls = try? result.get(), !urls.isEmpty else { return }
        guard urls.count <= limit else {
            message = String(localized: "At most \(limit) images.")
            failed = true
            return
        }
        isWorking = true
        Task {
            let checked = await Self.check(urls, type: type)
            isWorking = false
            if let problem = checked.problems.first {
                message = problem
                failed = true
            } else {
                pending = checked.files
                confirms = true
            }
        }
    }

    @concurrent
    nonisolated private static func check(_ urls: [URL], type: PlayImageType) async -> (files: [PlayUploadFile], problems: [String]) {
        var files: [PlayUploadFile] = []
        var problems: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                files.append(try PlayUploadFile(fileName: url.lastPathComponent, contents: Data(contentsOf: url), type: type))
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        return (files, problems)
    }

    private func upload(replacing: Bool) async {
        let files = pending
        pending = []
        isWorking = true
        do {
            try await releases.uploadPlayImages(package: package, language: language, type: type, files: files, replacing: replacing)
            message = String(localized: "Uploaded.")
            failed = false
            onUploaded()
        } catch {
            message = error.localizedDescription
            failed = true
        }
        isWorking = false
    }
}
