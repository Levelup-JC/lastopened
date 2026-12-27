import AppKit
import Carbon.HIToolbox

@main
enum LastOpenedApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?
    private lazy var panel = SearchPanel(model: AppModel(engine: .standard()))
    private let choices = [
        Hotkey.fallback,
        Hotkey(keyCode: UInt16(kVK_Space), modifiers: NSEvent.ModifierFlags([.control, .shift, .option]).rawValue),
        Hotkey(keyCode: UInt16(kVK_Space), modifiers: NSEvent.ModifierFlags([.command, .shift, .option]).rawValue)
    ]
    private var requested = HotkeyCenter.saved

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "LastOpened")
        status.button?.imagePosition = .imageLeading
        status.button?.toolTip = "LastOpened 0.2.3"
        item = status
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(withTitle: "LastOpened", action: nil, keyEquivalent: "").submenu = NSMenu()
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
        HotkeyCenter.onPressed = { [weak self] in
            guard let panel = self?.panel else { return }
            panel.model.summon(focused: panel.isVisible && panel.isKeyWindow)
        }
        refreshShortcut(save: false)
        showSearch()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSearch()
        return true
    }

    private func refreshShortcut(save: Bool) {
        panel.model.shortcutNotice = HotkeyCenter.register(requested, save: save)
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector?) -> NSMenuItem {
            let line = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            line.target = self
            return line
        }
        item?.button?.title = panel.model.shortcutNotice == nil ? " LastOpened" : " LastOpened !"
        _ = add("显示 LastOpened", #selector(showSearch))
        _ = add("收起搜索", #selector(hideSearch))
        menu.addItem(.separator())
        if let warning = panel.model.shortcutNotice {
            _ = add(warning, nil)
            _ = add("重试 " + requested.display, #selector(retryShortcut))
        }
        for (index, key) in choices.enumerated() {
            let line = add("使用 " + key.display, #selector(chooseShortcut(_:)))
            line.tag = index
            line.state = HotkeyCenter.active == key ? .on : .off
        }
        menu.addItem(.separator())
        let noise = add("排除系统与依赖目录", #selector(toggleNoise(_:)))
        noise.state = panel.model.engine.roots.first?.excludesNoise == true ? .on : .off
        _ = add("重新搜索", #selector(retrySearch))
        menu.addItem(.separator())
        _ = add("退出 LastOpened", #selector(quit))
        item?.menu = menu
    }

    @objc private func chooseShortcut(_ sender: NSMenuItem) {
        requested = choices[sender.tag]
        refreshShortcut(save: true)
        if panel.model.shortcutNotice != nil { showSearch() }
    }
    @objc private func retryShortcut() { refreshShortcut(save: true) }
    @objc private func toggleNoise(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.state != .on, forKey: "excludeNoiseDirectories")
        panel.model.engine = .standard()
        panel.model.retry()
        rebuildMenu()
    }
    @objc private func retrySearch() { showSearch(); panel.model.retry() }
    @objc private func showSearch() { panel.model.summon(focused: false) }
    @objc private func hideSearch() { panel.model.dismiss() }
    @objc private func quit() { NSApp.terminate(nil) }
}
