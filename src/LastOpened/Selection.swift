import Foundation

enum Key: Equatable { case up, down, escape, confirm, reveal, copy, space, other }
enum Intent: Equatable {
    case pass, handled, hide, showAndFocus, open(String), reveal(String), copy(String)
}

/// A row is actionable only for this exact edit, snapshot and selection.
struct RowToken: Equatable, Hashable {
    let generation: Int
    let revision: Int
    let id: String
}

struct Selection {
    private(set) var generation = 0
    private(set) var revision = 0
    private(set) var batch = -1
    private(set) var ids: [String] = []
    private(set) var selected: String?
    private(set) var visible = false
    private(set) var finished = false
    private(set) var composing = false
    private var consumed = false
    private var lastEvent: Int?
    private var suppressedEvent: Int?

    mutating func summon(focused: Bool) -> Intent {
        if visible && focused { hide(); return .hide }
        if !visible { invalidate(marked: false) }
        else { selected = nil; revision += 1 }
        visible = true
        return .showAndFocus
    }

    mutating func invalidate(marked: Bool) {
        generation += 1
        revision += 1
        batch = -1
        ids = []
        selected = nil
        finished = false
        consumed = false
        composing = marked
    }

    mutating func hide() {
        visible = false
        invalidate(marked: false)
    }

    mutating func blur() {
        revision += 1
        selected = nil
    }

    mutating func receive(_ items: [String], generation g: Int, sequence: Int, final: Bool) -> Bool {
        guard visible, !composing, !consumed, g == generation, sequence > batch,
              !finished, Set(items).count == items.count else { return false }
        batch = sequence
        finished = final
        display(items)
        return true
    }

    mutating func display(_ items: [String]) {
        revision += 1
        ids = items
        if let selected, !items.contains(selected) { self.selected = nil }
    }

    func token(_ id: String) -> RowToken {
        RowToken(generation: generation, revision: revision, id: id)
    }

    mutating func click(_ row: RowToken, focused: Bool, drawn: Bool) -> Bool {
        guard visible, focused, drawn, !consumed, !composing,
              row == token(row.id), ids.contains(row.id) else { return false }
        selected = row.id
        revision += 1
        return true
    }

    mutating func suppress(_ event: Int) { suppressedEvent = event }

    // Marked text owns this entire event, even when its final callback is unmarked.
    mutating func route(_ key: Key, event: Int, marked: Bool, repeated: Bool,
                        focused: Bool, painted: RowToken?, rowsVisible: Bool,
                        navigationStart: RowToken?) -> Intent {
        if marked || composing { suppress(event); return .pass }
        guard visible, focused, event != suppressedEvent else { return .pass }
        switch key {
        case .space, .other: return .pass
        case .escape: hide(); return .hide
        case .up, .down:
            guard !consumed, !ids.isEmpty, rowsVisible else { return .handled }
            if let navigationStart {
                _ = click(navigationStart, focused: focused, drawn: true)
                return .handled
            }
            let index = selected.flatMap { ids.firstIndex(of: $0) }
            let next = index.map { min(max(0, $0 + (key == .down ? 1 : -1)), ids.count - 1) } ?? 0
            if selected != ids[next] { selected = ids[next]; revision += 1 }
            return .handled
        case .confirm, .reveal, .copy:
            guard !consumed, !repeated, event != lastEvent else { return .handled }
            lastEvent = event
            guard let selected, ids.contains(selected), painted == token(selected) else { return .handled }
            if key == .copy { return .copy(selected) }
            consumed = true
            return key == .confirm ? .open(selected) : .reveal(selected)
        }
    }
}
