import AppKit
import SwiftUI

/// Borderless floating panel. Loses focus or Esc and it goes away.
final class SearchPanel: NSPanel {
    static let shared = SearchPanel()

    private let model = AppModel()
    private var monitor: Any?

    private init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        isMovableByWindowBackground = true

        let host = PanelHostingView(rootView: SearchView(model: model))
        contentView = host

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
    }

    func toggle() {
        if isVisible {
            orderOut(nil)
        } else {
            present()
        }
    }

    func present(with text: String? = nil) {
        if let text {
            model.setQuery(text)
        } else {
            model.clear()
        }
        resizeToContent()
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Keeps the top edge put and grows downward as results arrive.
    func resizeToContent() {
        guard let host = contentView else { return }
        let height = host.fittingSize.height
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let width: CGFloat = 680
        let top = isVisible ? frame.maxY : visible.maxY - 96
        let origin = NSPoint(x: visible.midX - width / 2, y: top - height)
        setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        // A non-activating panel resigns the moment another app is frontmost, which is
        // normal while it floats over whatever the user was doing. Only a real click
        // outside, handled below, or Esc should dismiss it.
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let point = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
            if contentView?.hitTest(point) == nil {
                orderOut(nil)
                return
            }
        }
        super.sendEvent(event)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard isVisible, event.window === self else { return false }
        switch event.keyCode {
        case 125: // down
            model.moveSelection(1)
            return true
        case 126: // up
            model.moveSelection(-1)
            return true
        case 36: // return
            if event.modifierFlags.contains(.command) {
                model.revealSelected()
            } else {
                model.openSelected()
            }
            return true
        case 53: // escape
            orderOut(nil)
            return true
        case 8 where event.modifierFlags.contains(.command): // cmd-c
            model.copySelectedPath()
            return true
        default:
            return false
        }
    }
}

/// Reports the SwiftUI layout height back to the panel whenever the result list changes.
final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        super.layout()
        guard let panel = window as? SearchPanel, panel.isVisible else { return }
        let height = fittingSize.height
        if abs(panel.frame.height - height) > 1 {
            panel.resizeToContent()
        }
    }
}
