import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state = Selection()
    @Published private(set) var query = ""
    @Published private(set) var hits: [FileHit] = []
    @Published private(set) var phase: SearchPhase = .idle
    @Published var statusText = "输入文件名开始搜索"
    @Published var shortcutNotice: String?
    @Published private(set) var issue = ""
    var engine: Search
    var holdingFile = false
    private var deferred: Snapshot?
    private var groups: [FileHit] = []
    private var expanded: Set<ApplicationInfo.Family> = []
    private var task: Task<Void, Never>?
    var observed: ((Snapshot) -> Void)?
    var perform: (Intent) -> Void = { _ in }

    init(engine: Search) { self.engine = engine }

    func summon(focused: Bool) {
        guard !holdingFile else { return }
        let wasVisible = state.visible
        let intent = state.summon(focused: focused)
        if !wasVisible || intent == .hide { reset() }
        perform(intent)
    }

    private func reset() {
        task?.cancel()
        task = nil
        hits = []
        groups = []
        expanded = []
        query = ""
        issue = ""
        phase = .idle
        statusText = "输入文件名开始搜索"
    }

    func dismiss() {
        guard !holdingFile else { return }
        deferred = nil
        state.hide()
        reset()
        perform(.hide)
    }

    func actionFailed(_ message: String) {
        task?.cancel()
        state.invalidate(marked: false)
        hits = []
        groups = []
        expanded = []
        phase = .failed(message)
        issue = message
        statusText = "操作未完成"
    }

    func retry() {
        guard state.visible, !state.composing, !query.isEmpty else { return }
        edit(query, marked: false, refresh: true)
    }

    func edit(_ text: String, marked: Bool, event: Int? = nil, refresh: Bool = false) {
        guard !holdingFile else { return }
        if let event { state.suppress(event) }
        guard refresh || text != query || state.composing != marked else { return }
        task?.cancel()
        state.invalidate(marked: marked)
        issue = ""
        hits = []
        groups = []
        expanded = []
        query = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !marked && !trimmed.isEmpty && state.visible else {
            phase = .idle
            statusText = marked ? "正在输入" : "输入文件名开始搜索"
            return
        }
        phase = .searching
        statusText = "正在搜索…"
        let generation = state.generation
        task = engine.start(trimmed) { [weak self] snapshot in
            self?.accept(snapshot, generation: generation)
        }
    }

    func accept(_ result: Snapshot, generation: Int) {
        if holdingFile {
            // Each delivery is a full snapshot. Freeze the visible rows and selection
            // until mouse-up, including the interval before AppKit recognizes a pan.
            if !state.finished, generation == state.generation, deferred?.final != true,
               result.sequence > (deferred?.sequence ?? state.batch) { deferred = result }
            return
        }
        let selected = state.selected.flatMap { id in hits.first { $0.id == id } }
        // Never transfer selection to a new representative or expand a group on refresh.
        let rows = Self.flatten(result.hits, expanded)
        guard state.receive(rows.map(\.id), generation: generation, sequence: result.sequence,
                            final: result.final) else { return }
        if let selected, let current = rows.first(where: { $0.id == selected.id }),
           current.application != selected.application || current.path != selected.path {
            state.blur()
        }
        groups = result.hits
        hits = rows
        let denied = result.denied.isEmpty ? "" : "未授权，已跳过 " + result.denied.joined(separator: "、")
        let warning = [denied, result.notice].filter { !$0.isEmpty }.joined(separator: " · ")
        issue = warning
        if result.final {
            phase = hits.isEmpty && !warning.isEmpty ? .failed(warning) : .done
            statusText = warning.isEmpty ? (groups.count >= 200 ? "前 200 项" : "\(groups.count) 项") : warning
        } else { statusText = "\(groups.count) 项 · 继续搜索…" }
        observed?(result)
    }

    private static func flatten(_ groups: [FileHit], _ open: Set<ApplicationInfo.Family>) -> [FileHit] {
        guard !open.isEmpty else { return groups }
        var result: [FileHit] = []
        for group in groups {
            result.append(group)
            if let family = group.application?.family, open.contains(family) {
                result.append(contentsOf: group.copies)
            }
        }
        return result
    }

    func isExpanded(_ hit: FileHit) -> Bool {
        hit.application?.family.map(expanded.contains) == true
    }

    @discardableResult
    func disclose(_ token: RowToken, open: Bool, focused: Bool, drawn: Bool) -> Bool {
        guard focused, drawn, state.visible, !state.composing, !holdingFile, token == state.token(token.id),
              let hit = hits.first(where: { $0.id == token.id }), let family = hit.application?.family,
              groups.contains(where: { $0.application?.family == family && !$0.copies.isEmpty })
        else { return false }
        if open { expanded.insert(family) } else { expanded.remove(family) }
        let rows = Self.flatten(groups, expanded)
        state.display(rows.map(\.id))
        hits = rows
        return true
    }

    func fileForPress(_ row: RowToken) -> FileHit? {
        guard state.visible, !state.composing, row == state.token(row.id),
              let hit = hits.first(where: { $0.id == row.id }), hit.dragIdentity != nil else { return nil }
        if let deferred, !deferred.hits.contains(where: {
            $0.id == hit.id && $0.path == hit.path && $0.dragIdentity == hit.dragIdentity
        }) { return nil }
        return hit
    }

    func resumeResults() {
        guard let result = deferred else { return }
        deferred = nil
        accept(result, generation: state.generation)
    }

    func blur() { if !holdingFile { state.blur() } }
    func block(_ event: Int) { state.suppress(event) }
    func click(_ row: RowToken, focused: Bool, drawn: Bool) {
        guard !holdingFile else { return }
        _ = state.click(row, focused: focused, drawn: drawn)
    }

    @discardableResult
    func key(_ key: Key, event: Int, marked: Bool = false, repeated: Bool = false,
             focused: Bool = true, painted: RowToken? = nil, rowsVisible: Bool = true,
             navigationStart: RowToken? = nil) -> Intent {
        guard !holdingFile else { return .handled }
        let intent = state.route(key, event: event, marked: marked, repeated: repeated,
                                 focused: focused, painted: painted, rowsVisible: rowsVisible,
                                 navigationStart: navigationStart)
        switch intent {
        case .hide: reset()
        case .open, .reveal:
            task?.cancel()
        case .copy(let id):
            guard let hit = hits.first(where: { $0.id == id }) else { return .handled }
            perform(.copy(hit.path))
            return intent
        case .pass, .handled: return intent
        default: break
        }
        perform(intent)
        return intent
    }
}
