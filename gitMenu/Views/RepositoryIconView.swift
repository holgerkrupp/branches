#if os(macOS)
import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Loads app icons once per repository, off the main thread.
@MainActor
enum RepositoryIconCache {
    private static var tasks: [String: Task<NSImage?, Never>] = [:]

    static func icon(for repository: Repository) async -> NSImage? {
        guard !repository.source.isRemote else { return nil }
        let url = repository.url
        if let task = tasks[url.path] { return await task.value }
        let task = Task { await load(url) }
        tasks[url.path] = task
        return await task.value
    }

    @concurrent
    private static func load(_ repository: URL) async -> NSImage? {
        guard let icon = AppIconLocator.locate(in: repository) else { return nil }
        if icon.pathExtension == "appiconset" {
            return AppIconLocator.largestImage(in: icon).flatMap { NSImage(contentsOf: $0) }
        }
        // macOS renders Icon Composer bundles itself.
        let request = QLThumbnailGenerator.Request(
            fileAt: icon,
            size: CGSize(width: 64, height: 64),
            scale: 2,
            representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

/// The repository's app icon, else the one of its App Store app, else `placeholder`.
struct RepositoryIconView<Placeholder: View>: View {
    let repository: Repository
    let size: CGFloat
    /// For repositories without a local copy to read an icon from.
    var storeURL: URL?
    @ViewBuilder let placeholder: Placeholder

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else if let storeURL {
                AsyncImage(url: storeURL) { icon in
                    icon.resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: repository.stableKey) {
            image = await RepositoryIconCache.icon(for: repository)
        }
    }
}
#endif
