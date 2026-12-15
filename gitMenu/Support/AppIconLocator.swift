import Foundation

/// Finds the icon of the app a repository builds.
nonisolated enum AppIconLocator {
    private static let ignoredFolders: Set<String> = ["build", "DerivedData", "Pods", "Carthage", "node_modules", "vendor", "external"]

    /// An Icon Composer `.icon` bundle or an `.appiconset` folder, preferring the main
    /// app's `AppIcon` over widget, watch and alternate icons.
    static func locate(in root: URL, maximumDepth: Int = 5) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        var best: (score: Int, url: URL)?
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited > 20_000 { break }

            let isIcon = ["icon", "appiconset"].contains(url.pathExtension)
            if isIcon {
                let score = score(url, depth: enumerator.level)
                if best == nil || score < best!.score || score == best!.score && url.path < best!.url.path {
                    best = (score, url)
                }
            }
            if isIcon || ignoredFolders.contains(url.lastPathComponent) || enumerator.level >= maximumDepth {
                enumerator.skipDescendants()
            }
        }
        return best?.url
    }

    /// Lower is better.
    private static func score(_ url: URL, depth: Int) -> Int {
        let path = url.deletingLastPathComponent().path.lowercased()
        let isSecondary = ["widget", "watch", "extension", "example", "test"].contains { path.contains($0) }
        return (isSecondary ? 1_000 : 0)
            + (url.deletingPathExtension().lastPathComponent == "AppIcon" ? 0 : 100)
            + (url.pathExtension == "icon" ? 0 : 10)
            + depth
    }

    /// The largest bitmap of an `.appiconset`.
    static func largestImage(in iconSet: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: iconSet, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .max { size($0) < size($1) }
    }

    private static func size(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
}
