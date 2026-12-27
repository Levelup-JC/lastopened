import Foundation

struct SearchRoot: Sendable {
    let url: URL
    let allowed: Bool
    let excludesNoise: Bool
    private let prefix: String

    init(url: URL, allowed: Bool, excludesNoise: Bool = true) {
        self.url = url
        self.allowed = allowed
        self.excludesNoise = excludesNoise
        prefix = url.path + "/"
    }

    var readable: Bool {
        guard allowed, url.isFileURL, Self.localPath(url.path),
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { return false }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && FileManager.default.isReadableFile(atPath: url.path)
    }

    static func localPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !["/Volumes", "/Network", "/net", "/home", "/System/Volumes"].contains {
            path == $0 || path.hasPrefix($0 + "/")
        }
    }

    func contains(_ path: String) -> Bool {
        return path.hasPrefix(prefix) && !path.contains("/../") && !path.contains("/./")
    }

    func excludes(_ path: String, application: Bool) -> Bool {
        guard excludesNoise else { return false }
        let excluded = application ? DirectoryScan.appSkipped : DirectoryScan.skipped
        return path.dropFirst(prefix.count).split(separator: "/").contains { excluded.contains(String($0)) }
    }
}

/// Cap ordinary candidates as before. Application packages only count after grouping.
struct CandidateLimit {
    private var ordinary = 0
    mutating func reached(afterApplication app: Bool) -> Bool {
        if !app { ordinary += 1 }
        return ordinary >= 20_000
    }
}

enum DirectoryScan {
    static let skipped: Set<String> = [
        "node_modules", ".git", "Library", "DerivedData", ".build", "Pods", "Caches", "Logs",
        ".next", "dist", "build", "vendor", ".cache", "__pycache__",
    ]
    static let appSkipped = skipped.subtracting(["build", "dist", "DerivedData"])

    // Executed only on the detached search task. Each emission is a full snapshot.
    static func scan(_ root: SearchRoot, _ query: PathQuery,
                     partial: ([FileHit]) -> Void) -> (hits: [FileHit], denied: Bool) {
        guard root.readable else { return ([], true) }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        var denied = false
        guard let files = FileManager.default.enumerator(at: root.url,
                includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in denied = true; return true }) else { return ([], true) }
        var hits: [FileHit] = []
        var limit = CandidateLimit()
        for case let url as URL in files {
            if Task.isCancelled { break }
            if (root.excludesNoise && appSkipped.contains(url.lastPathComponent)) || !root.contains(url.path) {
                files.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys) else { denied = true; continue }
            let app = values.isDirectory == true && url.pathExtension.lowercased() == "app"
            if app { files.skipDescendants() }
            guard values.isSymbolicLink != true, values.isRegularFile == true || app,
                  let score = query.score(url.path), !root.excludes(url.path, application: app) else { continue }
            hits.append(FileHit(id: url.path, name: url.lastPathComponent, path: url.path,
                                lastUsed: nil, modified: values.contentModificationDate, matchScore: score))
            if (app && hits.count == 1) || hits.count == 8 || hits.count == 64 { partial(hits) }
            if limit.reached(afterApplication: app) { break }
        }
        return (hits, denied)
    }
}
