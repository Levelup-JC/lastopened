import AppKit
import SwiftUI

/// A selected row must have actually drawn with the current token and still be in the viewport.
final class PaintProbe: NSView {
    var row: RowToken? { didSet { if row != oldValue { painted = nil; needsDisplay = true } } }
    private(set) var painted: RowToken?
    var receivesFilePress = false
    var receivesApplicationPress = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        receivesFilePress || receivesApplicationPress ? super.hitTest(point) : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { receivesFilePress }
    override var mouseDownCanMoveWindow: Bool { false }

    // The panel tracks this press across focus and view changes. Do not forward
    // it to a SwiftUI tap gesture or make this overlay the field editor.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        painted = nil
        (window as? SearchPanel)?.probes.add(self)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if !visibleRect.isEmpty { painted = row }
    }
    func shows(_ token: RowToken, in panel: NSWindow) -> Bool {
        window === panel && !isHiddenOrHasHiddenAncestor && visibleRect.height > bounds.height * 0.5
            && visibleRect.width > 0 && painted == token && row == token
    }
}

struct RowWitness: NSViewRepresentable {
    let token: RowToken
    let receivesFilePress: Bool
    let receivesApplicationPress: Bool
    func makeNSView(context: Context) -> PaintProbe { PaintProbe() }
    func updateNSView(_ view: PaintProbe, context: Context) {
        view.receivesFilePress = receivesFilePress
        view.receivesApplicationPress = receivesApplicationPress
        view.row = token
    }
    static func dismantleNSView(_ view: PaintProbe, coordinator: ()) { view.row = nil }
}

struct QueryField: NSViewRepresentable {
    let panel: SearchPanel
    let text: String
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "输入文件名、路径或应用名称"
        field.font = .systemFont(ofSize: 16)
        field.textColor = .white
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.delegate = panel
        panel.field = field
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        if field.currentEditor() == nil && field.stringValue != text { field.stringValue = text }
    }
}

final class SearchPanel: NSPanel, NSTextFieldDelegate {
    let model: AppModel
    weak var field: NSTextField?
    let probes = NSHashTable<PaintProbe>.weakObjects()
    private(set) var fileDrag: FileDrag!
    private var anchor: NSPoint?
    private var eventID = 0
    private var dispatching: NSEvent?
    private var markedAtEntry = false
    private var applicationPress: RowToken?

    init(model: AppModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 140),
                   styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        appearance = NSAppearance(named: .darkAqua)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isMovable = false
        let host = PanelHostingView(rootView: SearchView(model: model, panel: self))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        fileDrag = FileDrag(panel: self, host: host)
        model.perform = { [weak self] intent in self?.performIntent(intent) }
    }

    private func performIntent(_ intent: Intent) {
        switch intent {
        case .showAndFocus:
            if !isVisible {
                field?.stringValue = ""
                anchor = nil
            }
            resizeToContent()
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
            if let field { makeFirstResponder(field) }
            // The representable may attach after a first-launch layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isKeyWindow, self.editor == nil, let field = self.field else { return }
                self.makeFirstResponder(field)
            }
        case .hide:
            makeFirstResponder(nil)
            field?.stringValue = ""
            orderOut(nil)
        case .open, .reveal, .copy:
            SystemActions.live.dispatch(intent, model: model)
        default: break
        }
    }

    override var canBecomeKey: Bool { true }
    override func becomeKey() {
        super.becomeKey()
        if let field { makeFirstResponder(field) }
    }
    override func resignKey() {
        super.resignKey()
        if !fileDrag.restoringSelection { model.blur() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if model.state.visible && !fileDrag.restoringSelection { model.blur() }
    }

    var allowsFilePress: Bool {
        !hasAttachedSheet && editor?.hasMarkedText() != true
            && (editor?.string ?? field?.stringValue) == model.query
    }

    func paintedRow(at point: NSPoint) -> RowToken? {
        // NSView.hitTest takes its point in the superview's coordinates. Respect
        // clipping and any scroll bar over the row rather than guessing a row index.
        guard let host = contentView, let parent = host.superview,
              let probe = host.hitTest(parent.convert(point, from: nil)) as? PaintProbe,
              probe.window === self, !probe.isHiddenOrHasHiddenAncestor,
              let row = probe.row, probe.painted == row,
              probe.bounds.intersection(probe.visibleRect).contains(probe.convert(point, from: nil))
        else { return nil }
        return row
    }

    private var editor: NSTextView? { field?.currentEditor() as? NSTextView }
    private var ready: Bool {
        isVisible && isKeyWindow && occlusionState.contains(.visible) && !hasAttachedSheet
            && editor != nil && firstResponder === editor && editor?.string == model.query
    }
    private var hasAttachedSheet: Bool { attachedSheet != nil || NSApp.modalWindow != nil }

    func choose(_ token: RowToken) {
        guard editor?.hasMarkedText() == false else { return }
        model.click(token, focused: ready, drawn: shows(token))
    }

    private func applicationClick(_ event: NSEvent) -> Bool {
        guard event.window === self else { return false }
        if event.type == .leftMouseDown {
            applicationPress = nil
            guard let token = paintedRow(at: event.locationInWindow),
                  model.hits.contains(where: { $0.id == token.id && $0.application != nil }),
                  editor?.hasMarkedText() == false, ready, shows(token) else { return false }
            applicationPress = token
            return true
        }
        guard event.type == .leftMouseUp, let token = applicationPress else { return false }
        applicationPress = nil
        guard editor?.hasMarkedText() == false, ready, shows(token),
              paintedRow(at: event.locationInWindow) == token else { return true }
        if event.clickCount == 2 && model.state.selected == token.id {
            eventID &+= 1
            model.key(.confirm, event: eventID, painted: token)
        } else {
            choose(token)
        }
        return true
    }

    @discardableResult
    func disclose(_ token: RowToken, open: Bool) -> Bool {
        guard editor?.hasMarkedText() == false else { return false }
        return model.disclose(token, open: open, focused: ready, drawn: shows(token))
    }

    private func disclosureKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window === self, event.keyCode == 123 || event.keyCode == 124,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .option],
              dispatching == nil, let id = model.state.selected else { return false }
        return disclose(model.state.token(id), open: event.keyCode == 124)
    }
    private func shows(_ token: RowToken) -> Bool {
        probes.allObjects.contains { $0.shows(token, in: self) }
    }

    // Command equivalents may arrive before the field editor receives a keyDown.
    // Leave text editing, selections and IME events entirely to AppKit.
    private func copyPath(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window === self, event.keyCode == 8,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]) == .command,
              !event.isARepeat, dispatching == nil, ready, let editor,
              !editor.hasMarkedText(), !model.state.composing, editor.selectedRange().length == 0,
              let id = model.state.selected else { return false }
        let row = model.state.token(id)
        guard shows(row) else { return false }
        eventID &+= 1
        if case .copy = model.key(.copy, event: eventID, focused: ready, painted: row) { return true }
        return false
    }

    // Command-Return can stop at the key-equivalent stage without ever producing
    // an insertNewline: command. Never let it fall through to a plain open.
    private func revealSelection(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window === self,
              event.keyCode == 36 || event.keyCode == 76,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]) == .command,
              dispatching == nil, NSApp.isActive, ready, let editor,
              !editor.hasMarkedText(), !model.state.composing else { return false }
        guard !event.isARepeat, let id = model.state.selected else { return true }
        let row = model.state.token(id)
        guard shows(row) else { return true }
        eventID &+= 1
        model.key(.reveal, event: eventID, focused: ready, painted: row)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        fileDrag.consumes(event) || disclosureKey(event) || revealSelection(event) || copyPath(event)
            || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if fileDrag.consumes(event) || disclosureKey(event) || revealSelection(event) || copyPath(event) { return }
        if applicationClick(event) { return }
        if event.type == .leftMouseDown { fileDrag.mouseDown(event) }
        defer { if event.type == .leftMouseUp { fileDrag.mouseUp(event) } }
        guard event.type == .keyDown, event.window === self, let editor, firstResponder === editor else {
            super.sendEvent(event)
            return
        }
        eventID &+= 1
        let previous = (dispatching, markedAtEntry)
        dispatching = event
        markedAtEntry = editor.hasMarkedText() || model.state.composing
        if markedAtEntry { model.block(eventID) }
        defer { (dispatching, markedAtEntry) = previous }
        // Let AppKit and the active input method process the key before interpreting a command.
        super.sendEvent(event)
        if self.editor === editor, model.state.visible,
           editor.string != model.query || editor.hasMarkedText() != model.state.composing {
            model.edit(editor.string, marked: editor.hasMarkedText(), event: eventID)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let editor else { return }
        model.edit(editor.string, marked: editor.hasMarkedText(), event: dispatching == nil ? nil : eventID)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let event = dispatching, control === field, editor === textView,
              !markedAtEntry, !textView.hasMarkedText(), !model.state.composing else { return false }
        let key: Key
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            guard event.keyCode == 36 || event.keyCode == 76 else { return false }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift, .function]).isEmpty
            else { return true }
            key = .confirm
        case #selector(NSResponder.moveUp(_:)): key = .up
        case #selector(NSResponder.moveDown(_:)): key = .down
        case #selector(NSResponder.cancelOperation(_:)): key = .escape
        default: return false
        }
        let row = model.state.selected.map(model.state.token)
        let painted = row.flatMap { shows($0) ? $0 : nil }
        // Only an arrow may acquire a new anchor. Probe enumeration has no visual order.
        var start: RowToken?
        if (key == .up || key == .down) && painted == nil {
            let visible = Set(probes.allObjects.compactMap { probe -> RowToken? in
                guard let token = probe.row, probe.shows(token, in: self) else { return nil }
                return token
            })
            let ordered = model.state.ids.map(model.state.token).filter(visible.contains)
            if row == nil, ordered.first?.id == model.state.ids.first {
                start = ordered.first
            } else {
                start = key == .down ? ordered.first : ordered.last
            }
        }
        return model.key(key, event: eventID, repeated: event.isARepeat, focused: ready,
                         painted: painted, rowsVisible: painted != nil || start != nil,
                         navigationStart: start) != .pass
    }

    /// Keeps the top edge put and grows downward as results arrive.
    func resizeToContent() {
        guard let host = contentView else { return }
        let height = host.fittingSize.height
        let width: CGFloat = 680
        if anchor == nil {
            guard let visible = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
            anchor = NSPoint(x: floor(visible.midX - width / 2), y: visible.maxY - 96)
        }
        guard let anchor, height > 0 else { return }
        let target = NSRect(x: anchor.x, y: anchor.y - ceil(height), width: width, height: ceil(height))
        if frame != target { setFrame(target, display: true, animate: false) }
    }
}
/// Reports the SwiftUI layout height back to the panel whenever the result list changes.
final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        super.layout()
        guard let panel = window as? SearchPanel, panel.isVisible else { return }
        let height = fittingSize.height
        if panel.frame.height != ceil(height) {
            panel.resizeToContent()
        }
    }
}
