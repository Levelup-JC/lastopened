import Foundation

/// Walks the file system when Spotlight returns nothing useful, for example a query
/// that names only folders. Skips dependency and cache directories, which dwarf
/// everything else and are never what someone is looking for.
enum DirectoryScan {
    private static let skipped: Set<String> = [
        "node_modules", ".git", "Library", "DerivedData", ".build", "Pods",
        ".next", "dist", "build", "vendor", ".cache", "__pycache__",
    ]

    static func files(under root: URL, matching query: PathQuery, limit: Int) -> [FileHit] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var hits: [FileHit] = []
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if values?.isDirectory == true { continue }
            guard query.matches(url.path) else { continue }
            hits.append(
                FileHit(
                    id: url.path,
                    name: url.lastPathComponent,
                    path: url.path,
                    lastUsed: nil,
                    modified: values?.contentModificationDate
                )
            )
            if hits.count >= limit { break }
        }
        return hits
    }
}
