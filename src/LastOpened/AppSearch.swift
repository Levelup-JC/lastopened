import AppKit
import Foundation

/// Finds installed application bundles by the name the user typed.
/// File search stays inside the home directory; this only adds the app itself.
enum AppSearch {
    /// A query names an app when the bundle name or its name without ".app" contains it.
    static func matches(name: String, query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let bare = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        return contains(name, text) || contains(bare, text)
    }

    /// Exact bundle names come before partial names, and every app comes before a same-named file.
    static func ordered(_ apps: [FileHit], files: [FileHit]) -> [FileHit] {
        let rankedApps = apps.sorted {
            if $0.matchScore != $1.matchScore { return $0.matchScore < $1.matchScore }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
        let sameName = files.filter { $0.matchScore == 0 }
        let others = files.filter { $0.matchScore != 0 }
        return rankedApps + sameName + others
    }

    /// Launch Services resolves exact names, including apps outside standard folders.
    static func application(named query: String) -> FileHit? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let path = NSWorkspace.shared.fullPath(forApplication: text) else { return nil }
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard SearchRoot.localPath(path), path.lowercased().hasSuffix(".app"),
              FileManager.default.isReadableFile(atPath: path),
              matches(name: name, query: text) else { return nil }
        return FileHit(id: path, name: name, path: path, lastUsed: nil, modified: nil, matchScore: 0)
    }

    struct Matches: Sendable {
        var hits: [FileHit] = []
        var unavailable = false
        var running: Set<String> = []
        var installations: [String] = []
    }

    static func runningPaths() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, let url = app.bundleURL, url.pathExtension.lowercased() == "app",
                  SearchRoot.localPath(url.path) else { return nil }
            return url.path
        })
    }

    /// Resolve partial and localized names without walking inside application packages.
    static func discover(_ text: String, folders: [URL], exact: FileHit?) -> Matches {
        let fs = FileManager.default
        var result = Matches(installations: folders.map(\.path))
        if let exact { result.hits.append(exact) }
        let parsed = PathQuery.parse(text)
        for folder in folders {
            guard SearchRoot.localPath(folder.path), fs.fileExists(atPath: folder.path) else { continue }
            guard let files = fs.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                           options: [.skipsPackageDescendants, .skipsHiddenFiles],
                                           errorHandler: { _, _ in result.unavailable = true; return true })
            else { result.unavailable = true; continue }
            for case let url as URL in files {
                if Task.isCancelled { return result }
                if files.level >= 3 { files.skipDescendants() }
                guard url.pathExtension.lowercased() == "app" else { continue }
                files.skipDescendants()
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let name = url.lastPathComponent
                let nameMatches = matches(name: name, query: text)
                let localized = nameMatches || parsed.contiguousPath != nil
                    ? name : fs.displayName(atPath: url.path)
                if parsed.contiguousPath != nil {
                    guard parsed.matches(url.path) else { continue }
                } else if !nameMatches && !matches(name: localized, query: text) {
                    continue
                }
                let exactName = [name, String(name.dropLast(4)), localized].contains {
                    $0.localizedCaseInsensitiveCompare(text) == .orderedSame
                }
                result.hits.append(FileHit(id: url.path, name: name, path: url.path, lastUsed: nil,
                                           modified: nil, matchScore: exactName ? 0 : 1))
            }
        }
        return result
    }

    private static func contains(_ value: String, _ query: String) -> Bool {
        value.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) != nil
    }
}
