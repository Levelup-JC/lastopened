import Foundation

struct Snapshot: Sendable {
    let sequence: Int
    let hits: [FileHit]
    let denied: [String]
    let final: Bool
    let backendMS: Double
    let source: String
    var notice = ""
}

struct Search: Sendable {
    let roots: [SearchRoot]
    var applications: @Sendable (String) -> AppSearch.Matches = { _ in .init() }
    var useSpotlight = false
    var debounceMS = 90
    var followAbsolutePath = false

    static func local(home: URL, applicationFolders: [URL], excludesNoise: Bool = true,
                      running: @escaping @Sendable () -> Set<String> = { [] },
                      lookup: @escaping @Sendable (String) -> FileHit? = AppSearch.application(named:)) -> Search {
        Search(roots: [SearchRoot(url: home, allowed: true, excludesNoise: excludesNoise)],
               applications: { text in
                   let exact = text.contains("/") ? nil : lookup(text)
                   var result = AppSearch.discover(text, folders: applicationFolders, exact: exact)
                   result.running = running()
                   let parsed = PathQuery.parse(text)
                   let root = SearchRoot(url: home, allowed: true, excludesNoise: excludesNoise)
                   for path in result.running where root.contains(path) {
                       guard let score = parsed.score(path),
                             !root.excludes(path, application: true),
                             FileManager.default.isReadableFile(atPath: path) else { continue }
                       result.hits.append(FileHit(id: path, name: (path as NSString).lastPathComponent,
                           path: path, lastUsed: nil, modified: nil, matchScore: score))
                   }
                   return result
               }, useSpotlight: true, followAbsolutePath: true)
    }

    static func standard() -> Search {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return local(home: home, applicationFolders: [
            URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications")
        ], excludesNoise: UserDefaults.standard.object(forKey: "excludeNoiseDirectories") as? Bool ?? true,
           running: AppSearch.runningPaths)
    }

    private func scopes(_ query: PathQuery) -> [SearchRoot] {
        guard followAbsolutePath, let path = query.contiguousPath, path.hasPrefix("/") else { return roots }
        let parent = path.hasSuffix("/") ? path : (path as NSString).deletingLastPathComponent
        guard parent.count > 1 else { return roots }
        if !SearchRoot.localPath(parent) {
            return [SearchRoot(url: URL(fileURLWithPath: parent, isDirectory: true), allowed: false)]
        }
        let url = URL(fileURLWithPath: parent, isDirectory: true).standardizedFileURL
        guard url.path != "/" else { return roots }
        return [SearchRoot(url: url, allowed: SearchRoot.localPath(url.path),
                           excludesNoise: roots.first?.excludesNoise ?? true)]
    }

    func start(_ text: String, deliver: @escaping @MainActor @Sendable (Snapshot) -> Void) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            if self.debounceMS > 0 {
                do { try await Task.sleep(for: .milliseconds(self.debounceMS)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let begin = DispatchTime.now().uptimeNanoseconds
            let (term, version) = Self.applicationQuery(text)
            let query = PathQuery.parse(term)
            let catalog = self.applications(term)
            var copies = ApplicationCopies(catalog)
            guard !Task.isCancelled else { return }
            var appIDs = Set<String>()
            let apps = catalog.hits.filter { appIDs.insert($0.id).inserted }
            var notices: [String] = catalog.unavailable ? ["部分应用目录不可读"] : []
            var files: [FileHit] = []
            var denied: [String] = []
            var sequence = 0
            var source = "directory"
            var catalogRows: [FileHit]?
            func emit(_ partial: [FileHit], final: Bool = false, preview: [FileHit]? = nil) {
                guard !Task.isCancelled else { return }
                var seen = appIDs
                let unique = (files + partial).filter { seen.insert($0.id).inserted }
                let bundles = unique.filter { $0.path.lowercased().hasSuffix(".app") }
                let ranked = version == nil ? Self.ranked(unique.filter { !$0.path.lowercased().hasSuffix(".app") }) : []
                let rows: [FileHit]
                if let preview { rows = copies.rows(preview, version: version) }
                else if bundles.isEmpty, let catalogRows { rows = catalogRows }
                else {
                    rows = copies.rows(apps + bundles, version: version)
                    if bundles.isEmpty { catalogRows = rows }
                }
                guard !Task.isCancelled else { return }
                let hits = AppSearch.ordered(rows, files: Self.labeled(ranked)).prefix(200).map { hit in
                    var row = hit
                    row.dragIdentity = FileIdentity(hit.path)
                    return row
                }
                sequence += 1
                let snapshot = Snapshot(sequence: sequence, hits: hits, denied: denied, final: final,
                    backendMS: Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6, source: source,
                    notice: notices.joined(separator: " · "))
                // Main queue is FIFO. The receiver also rejects stale generations and reversed batches.
                DispatchQueue.main.async { deliver(snapshot) }
            }
            if !apps.isEmpty {
                source = "applications"
                if apps.count > 32 {
                    let live = apps.filter { catalog.running.contains($0.path) }
                    emit([], preview: live.isEmpty ? Array(apps.prefix(8)) : live)
                }
                emit([])
            }
            for root in self.scopes(query) {
                guard !Task.isCancelled else { return }
                guard root.readable else {
                    if !SearchRoot.localPath(root.url.path) { notices.append("仅支持本机目录") }
                    else if root.allowed && !FileManager.default.fileExists(atPath: root.url.path) {
                        notices.append("目录不存在或不可访问，请检查路径")
                    } else { denied.append(root.url.lastPathComponent) }
                    continue
                }
                var indexed: [FileHit] = []
                if self.useSpotlight && !query.fileNameContains.isEmpty {
                    let spotlight = SpotlightSearch(root, query)
                    for await update in spotlight.results() {
                        guard !Task.isCancelled else { return }
                        guard case .rows(let batch) = update else {
                            indexed = []
                            notices.append("Spotlight 不可用或超时，已改用目录搜索")
                            continue
                        }
                        let changed = indexed != batch
                        indexed = batch
                        source = "spotlight"
                        if changed && !batch.isEmpty && batch.count <= 8 && !Task.isCancelled { emit(batch) }
                    }
                }
                guard !Task.isCancelled else { return }
                if indexed.isEmpty {
                    source = "directory"
                    let result = DirectoryScan.scan(root, query) { emit($0) }
                    if result.denied { notices.append("部分目录不可读或已移除") }
                    files += result.hits
                } else { files += indexed }
            }
            emit([], final: true)
        }
    }

    /// An explicit suffix filters the members before folding. Leave literal paths alone.
    static func applicationQuery(_ text: String) -> (String, String?) {
        guard !text.contains("/"), let separator = text.range(of: " @", options: .backwards),
              separator.lowerBound != text.startIndex else { return (text, nil) }
        let version = text[separator.upperBound...]
        guard version.first?.isNumber == true, version.last?.isNumber == true,
              version.allSatisfy({ $0.isNumber || $0 == "." }) else { return (text, nil) }
        return (String(text[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces), String(version))
    }
    /// Exact names and tight path matches first, then the most recent activity.
    static func ranked(_ hits: [FileHit]) -> [FileHit] {
        hits.sorted {
            if $0.matchScore != $1.matchScore { return $0.matchScore < $1.matchScore }
            if $0.lastActivity != $1.lastActivity { return $0.lastActivity > $1.lastActivity }
            return $0.path < $1.path
        }
    }
    /// Marks, inside each same-name group, the copy opened most recently and the copy modified most recently.
    static func labeled(_ hits: [FileHit]) -> [FileHit] {
        var groups: [String: [Int]] = [:]
        for (index, hit) in hits.enumerated() {
            groups[hit.name, default: []].append(index)
        }
        var result = hits
        for indexes in groups.values where indexes.count > 1 {
            let opened = indexes.max { lhs, rhs in
                (hits[lhs].lastUsed ?? .distantPast) < (hits[rhs].lastUsed ?? .distantPast)
            }
            let modified = indexes.max { lhs, rhs in
                (hits[lhs].modified ?? .distantPast) < (hits[rhs].modified ?? .distantPast)
            }
            if let opened, hits[opened].lastUsed != nil {
                result[opened].isMostRecentlyOpened = true
            }
            if let modified, hits[modified].modified != nil {
                result[modified].isMostRecentlyModified = true
            }
        }
        return result
    }
}
