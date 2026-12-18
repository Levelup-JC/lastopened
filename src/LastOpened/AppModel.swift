import AppKit
import Combine
import Foundation

/// One Spotlight hit, plus the labels we add when several results share a name.
struct FileHit: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let lastUsed: Date?
    let modified: Date?
    var isMostRecentlyOpened: Bool = false
    var isMostRecentlyModified: Bool = false
    /// How loosely the path matched. Lower comes first; zero is an exact match.
    var matchScore: Int = 0

    /// The newer of the two dates. Files with no open record still sort by when they changed.
    var lastActivity: Date { max(lastUsed ?? .distantPast, modified ?? .distantPast) }

    var url: URL { URL(fileURLWithPath: path) }
}

enum SearchPhase: Equatable {
    case idle
    case searching
    case done
    case failed(String)
}

/// Owns the query, the result list, and which row is selected.
@MainActor
final class AppModel: ObservableObject {
    @Published var query: String = ""
    @Published var hits: [FileHit] = []
    @Published var selection: Int = 0
    @Published var phase: SearchPhase = .idle
    @Published var statusText: String = "输入文件名开始搜索"

    /// Home directory. Spotlight still only returns what the user can read.
    let searchRoot: URL = FileManager.default.homeDirectoryForCurrentUser

    static let resultLimit = 200

    private let engine = SpotlightSearch()
    private var debounce: Task<Void, Never>?
    private var requestID = 0
    /// The text the running Spotlight query was started with, so keystrokes do not restart it.
    private var activeQuery = ""

    func setQuery(_ text: String) {
        query = text
        queryChanged(text)
    }

    /// Called after the field text changes. The field itself owns the text.
    func queryChanged(_ text: String) {
        selection = 0
        debounce?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            requestID += 1
            activeQuery = ""
            engine.stop()
            hits = []
            phase = .idle
            statusText = "输入文件名开始搜索"
            return
        }
        phase = .searching
        statusText = "正在搜索…"
        let id = requestID + 1
        requestID = id
        debounce = Task { [weak self] in
            // Wait until typing pauses. A short delay restarts Spotlight on every
            // keystroke, and the first query then blocks the one for the full text.
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            await self?.runSearch(trimmed, requestID: id)
        }
    }

    func clear() {
        setQuery("")
    }

    func moveSelection(_ delta: Int) {
        guard !hits.isEmpty else { return }
        let next = min(max(selection + delta, 0), hits.count - 1)
        selection = next
    }

    /// Opens the file with Launch Services, which is what updates kMDItemLastUsedDate.
    func openSelected() {
        guard let hit = selectedHit else { return }
        NSWorkspace.shared.open(hit.url)
        SearchPanel.shared.orderOut(nil)
    }

    func revealSelected() {
        guard let hit = selectedHit else { return }
        NSWorkspace.shared.activateFileViewerSelecting([hit.url])
        SearchPanel.shared.orderOut(nil)
    }

    func copySelectedPath() {
        guard let hit = selectedHit else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(hit.path, forType: .string)
        statusText = "已复制路径"
    }

    var selectedHit: FileHit? {
        guard hits.indices.contains(selection) else { return nil }
        return hits[selection]
    }

    private func runSearch(_ text: String, requestID id: Int) async {
        let parsed = PathQuery.parse(text)
        let root = searchRoot
        // A newer keystroke already replaced this text. Drop it instead of cancelling the query.
        guard text == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        activeQuery = text
        var found: [FileHit]
        if parsed.fileNameContains.isEmpty {
            found = DirectoryScan.files(under: root, matching: parsed, limit: Self.candidateLimit)
        } else {
            let outcome = await engine.search(
                nameContains: parsed.fileNameContains,
                under: root,
                limit: Self.candidateLimit,
                keep: { Self.accepted($0.path, parsed: parsed) }
            )
            guard id == requestID else { return }
            switch outcome {
            case .success(let spotlight):
                found = spotlight.filter { Self.accepted($0.path, parsed: parsed) }
                if found.isEmpty {
                    found = DirectoryScan.files(under: root, matching: parsed, limit: Self.candidateLimit)
                }
            case .failure(let error):
                found = DirectoryScan.files(under: root, matching: parsed, limit: Self.candidateLimit)
                if found.isEmpty {
                    hits = []
                    phase = .failed(error.localizedDescription)
                    statusText = "搜索失败：\(error.localizedDescription)"
                    return
                }
            }
        }
        guard id == requestID else { return }
        do {
            found = found.compactMap { hit -> FileHit? in
                guard let score = parsed.score(hit.path) else { return nil }
                var copy = hit
                copy.matchScore = score
                return copy
            }
            hits = Self.labeled(Self.ranked(found))
            if hits.count > Self.resultLimit { hits = Array(hits.prefix(Self.resultLimit)) }
            selection = 0
            phase = .done
            if hits.isEmpty {
                statusText = "没有匹配的文件"
            } else if hits.count >= Self.resultLimit {
                statusText = "显示前 \(Self.resultLimit) 项，缩短关键词可以看到更多"
            } else {
                statusText = "\(hits.count) 项"
            }
        }
    }

    /// How many files the directory fallback reads before it stops. Spotlight has its own cap.
    static let candidateLimit = 20000

    /// Exact names and tight path matches first, then the most recent activity.
    static func ranked(_ hits: [FileHit]) -> [FileHit] {
        hits.sorted {
            if $0.matchScore != $1.matchScore { return $0.matchScore < $1.matchScore }
            return $0.lastActivity > $1.lastActivity
        }
    }

    /// Library, caches, logs and dependency trees are noise. Turn off in the menu.
    static let excludedComponents: Set<String> = [
        "Library", "node_modules", ".git", "DerivedData", "Caches", "Logs",
        ".build", "Pods", ".next", "dist", "build", "vendor", ".cache", "__pycache__",
    ]

    nonisolated private static var defaults: UserDefaults {
        UserDefaults(suiteName: "app.levelup.lastopened") ?? .standard
    }

    nonisolated static var excludesNoise: Bool {
        get { defaults.object(forKey: "excludeNoiseDirectories") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "excludeNoiseDirectories") }
    }

    static func accepted(_ path: String, parsed: PathQuery) -> Bool {
        guard parsed.matches(path) else { return false }
        guard excludesNoise else { return true }
        let components = Set(path.split(separator: "/").map(String.init))
        return components.isDisjoint(with: excludedComponents)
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

struct SpotlightFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
