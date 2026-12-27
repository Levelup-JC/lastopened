import AppKit
import Darwin

/// Captured off the main thread for the displayed search results only.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birth: timespec
    let modified: timespec
    let size: off_t

    init?(_ path: String) {
        var info = stat()
        guard SearchRoot.localPath(path), !path.lowercased().hasSuffix(".app"),
              lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        self.init(info)
    }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        birth = info.st_birthtimespec
        modified = info.st_mtimespec
        size = info.st_size
    }

    static func == (a: Self, b: Self) -> Bool {
        a.device == b.device && a.inode == b.inode && a.size == b.size
            && a.birth.tv_sec == b.birth.tv_sec && a.birth.tv_nsec == b.birth.tv_nsec
            && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
    }
}

/// Keep the original inode alive until AppKit finishes. Do not bridge the reference
/// back through Swift URL, which can eagerly convert it to a reusable path.
final class DragFile {
    let url: NSURL
    let hit: FileHit
    private let handle: FileHandle

    init?(_ hit: FileHit) {
        guard let identity = hit.dragIdentity, identity == FileIdentity(hit.path) else { return nil }
        let fd = open(hit.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, identity == FileIdentity(info),
              let reference = CFURLCreateFileReferenceURL(nil, hit.url as CFURL, nil) else { return nil }
        url = reference.takeRetainedValue() as NSURL
        self.hit = hit
        guard valid else { return nil }
    }

    var valid: Bool {
        url.isFileURL && url.path == hit.path && FileIdentity(hit.path) == hit.dragIdentity
            && FileManager.default.isReadableFile(atPath: hit.path)
    }

    @MainActor func item(at point: NSPoint) -> NSDraggingItem {
        let label = NSAttributedString(string: hit.name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = NSSize(width: min(360, ceil(label.size().width)) + 54, height: 40)
        let preview = NSImage(size: size)
        preview.lockFocus()
        NSColor(white: 0.12, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 8, yRadius: 8).fill()
        FileIconCache.image(for: hit.path).draw(in: NSRect(x: 5, y: 4, width: 32, height: 32))
        label.draw(with: NSRect(x: 43, y: 11, width: size.width - 52, height: 18),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        preview.unlockFocus()
        let item = NSDraggingItem(pasteboardWriter: url)
        item.setDraggingFrame(NSRect(x: point.x - 21, y: point.y - 20, width: size.width, height: size.height),
                              contents: preview)
        return item
    }
}

@MainActor
final class FileDrag: NSObject, NSGestureRecognizerDelegate, NSDraggingSource {
    private unowned let panel: SearchPanel
    private var press: (token: RowToken, file: DragFile, event: NSEvent)?
    private var dragging = false
    private var cancelled = false
    private(set) var restoringSelection = false
    private var cancelledAt: TimeInterval = -1

    init(panel: SearchPanel, host: NSView) {
        self.panel = panel
        super.init()
        let pan = NSPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.delegate = self
        pan.delaysPrimaryMouseButtonEvents = false
        host.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        press != nil
    }

    // NSWindow gets mouseDown before the field editor, SwiftUI or a recognizer
    // can change focus. Capture only a unique, actually painted row at that point.
    func mouseDown(_ event: NSEvent) {
        guard !dragging else { return }
        if press != nil { finish([]) }
        restoringSelection = false
        guard event.window === panel, panel.allowsFilePress,
              let token = panel.paintedRow(at: event.locationInWindow),
              let hit = panel.model.fileForPress(token), let file = DragFile(hit) else { return }
        press = (token, file, event)
        panel.model.holdingFile = true
    }

    func mouseUp(_ event: NSEvent) {
        guard !dragging, let press else { return }
        let click = event.window === panel && panel.paintedRow(at: event.locationInWindow) == press.token
            && press.file.valid
        self.press = nil
        panel.model.holdingFile = false
        if click { panel.choose(press.token) }
        panel.model.resumeResults()
    }

    @objc private func pan(_ recognizer: NSPanGestureRecognizer) {
        guard recognizer.state == .began, let host = recognizer.view, let press else { return }
        guard let item = begin(at: recognizer.location(in: host)) else { return }
        host.beginDraggingSession(with: [item], event: press.event, source: self)
    }

    func begin(at point: NSPoint) -> NSDraggingItem? {
        guard let press, !dragging else { return nil }
        guard panel.model.fileForPress(press.token) == press.file.hit, press.file.valid else {
            finish([])
            return nil
        }
        dragging = true
        return press.file.item(at: point)
    }

    var operation: NSDragOperation {
        guard dragging, !cancelled, let press, press.file.valid,
              panel.model.fileForPress(press.token) != nil else { return [] }
        return .copy
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? operation : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        finish(operation)
    }

    func finish(_ result: NSDragOperation) {
        guard press != nil else { return }
        let accepted = result == .copy && operation == .copy
        press = nil
        dragging = false
        cancelled = false
        panel.model.holdingFile = false
        if accepted { panel.model.dismiss() }
        else {
            restoringSelection = true
            cancelledAt = ProcessInfo.processInfo.systemUptime
            panel.model.resumeResults()
        }
    }

    func consumes(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        if event.keyCode == 53 {
            if press != nil {
                if dragging { cancelled = true }
                else { finish([]) }
                return true
            }
            if event.timestamp <= cancelledAt || (cancelledAt >= 0 && event.isARepeat) { return true }
        }
        restoringSelection = false
        cancelledAt = -1
        return press != nil
    }
}
