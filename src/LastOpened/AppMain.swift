import AppKit
import SwiftUI

@main
struct FileSearchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // A menu-bar app has no window of its own. Settings stays empty on purpose:
        // the shortcut is changed from the status-item menu, which is always reachable.
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "LastOpened")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "LastOpened"
        }
        item.menu = makeMenu()
        statusItem = item

        HotkeyCenter.onPressed = { SearchPanel.shared.toggle() }
        HotkeyCenter.start()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(injectQuery(_:)),
            name: Notification.Name("app.levelup.lastopened.inject"),
            object: nil
        )
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let show = NSMenuItem(title: "显示搜索", action: #selector(showSearch), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(HotkeyMenuItem())
        let noise = NSMenuItem(title: "排除系统与依赖目录", action: #selector(toggleNoise), keyEquivalent: "")
        noise.target = self
        noise.state = AppModel.excludesNoise ? .on : .off
        menu.addItem(noise)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 LastOpened", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @MainActor @objc private func showSearch() {
        SearchPanel.shared.present()
    }

    /// Lets a test feed a query without going through the input method.
    @MainActor @objc private func injectQuery(_ notification: Notification) {
        guard let text = notification.object as? String else { return }
        SearchPanel.shared.present(with: text)
    }

    @MainActor @objc private func toggleNoise(_ sender: NSMenuItem) {
        AppModel.excludesNoise.toggle()
        sender.state = AppModel.excludesNoise ? .on : .off
    }

    @MainActor @objc private func quit() {
        NSApp.terminate(nil)
    }
}
