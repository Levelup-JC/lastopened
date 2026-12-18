import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A global shortcut stored as a key code plus modifier flags.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt

    /// Shift-Option-Space. Command-space is Spotlight, and option-command-space,
    /// control-space and control-option-space are often already taken.
    static let fallback = Hotkey(keyCode: UInt16(kVK_Space), modifiers: UInt(NSEvent.ModifierFlags([.shift, .option]).rawValue))

    var carbonModifiers: UInt32 {
        var flags: UInt32 = 0
        let mods = NSEvent.ModifierFlags(rawValue: modifiers)
        if mods.contains(.command) { flags |= UInt32(cmdKey) }
        if mods.contains(.option) { flags |= UInt32(optionKey) }
        if mods.contains(.control) { flags |= UInt32(controlKey) }
        if mods.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    var display: String {
        let mods = NSEvent.ModifierFlags(rawValue: modifiers)
        var text = ""
        if mods.contains(.control) { text += "⌃" }
        if mods.contains(.option) { text += "⌥" }
        if mods.contains(.shift) { text += "⇧" }
        if mods.contains(.command) { text += "⌘" }
        text += Self.keyName(keyCode)
        return text
    }

    static func keyName(_ keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "Esc"
        case kVK_Delete: return "⌫"
        case kVK_ANSI_A...kVK_ANSI_Z:
            let letters = "abcdefghijklmnopqrstuvwxyz"
            let index = letters.index(letters.startIndex, offsetBy: Int(keyCode) - kVK_ANSI_A)
            return String(letters[index]).uppercased()
        default:
            return "键\(keyCode)"
        }
    }
}

/// Registers one global hotkey and keeps it in UserDefaults so the menu can change it.
enum HotkeyCenter {
    private static let defaultsKey = "showSearchHotkey"
    private static var defaults: UserDefaults { UserDefaults(suiteName: "app.levelup.lastopened") ?? .standard }
    // Carbon registration is main-thread only. The handler hops back to the main actor before calling out.
    nonisolated(unsafe) private static var hotKeyID = EventHotKeyID(signature: OSType(0x4653_5343), id: 1) // 'FSSC'
    nonisolated(unsafe) private static var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private static var handlerInstalled = false
    nonisolated(unsafe) static var onPressed: (@MainActor () -> Void)?

    static var current: Hotkey {
        get {
            guard let data = defaults.data(forKey: defaultsKey),
                  let value = try? JSONDecoder().decode(Hotkey.self, from: data) else {
                return .fallback
            }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: defaultsKey)
            }
            register(newValue)
        }
    }

    static func start() {
        installHandler()
        register(current)
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var identifier = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            if identifier.signature == HotkeyCenter.signature {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { HotkeyCenter.onPressed?() }
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }

    /// Read from the Carbon callback, which cannot capture context.
    private static var signature: UInt32 { hotKeyID.signature }

    private static func register(_ hotkey: Hotkey) {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotkey.keyCode),
            hotkey.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        hotKeyRef = status == noErr ? ref : nil
    }
}

/// A menu item that shows the current shortcut and records a new one on click.
final class HotkeyMenuItem: NSMenuItem {
    private var recording = false
    private var monitor: Any?
    nonisolated(unsafe) static weak var shared: HotkeyMenuItem?

    init() {
        super.init(title: "", action: nil, keyEquivalent: "")
        target = self
        action = #selector(beginRecording)
        HotkeyMenuItem.shared = self
        refreshTitle()
    }

    required init(coder: NSCoder) { fatalError() }

    private func refreshTitle() {
        title = recording ? "请按下新的快捷键…" : "快捷键：\(HotkeyCenter.current.display)"
    }

    @objc private func beginRecording() {
        recording = true
        refreshTitle()
        // Local monitors see every key while the app is active, so arm this only
        // after the menu has closed and the user is actually choosing a shortcut.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                HotkeyMenuItem.shared?.armMonitor()
            }
        }
    }

    fileprivate func armMonitor() {
        guard recording else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            MainActor.assumeIsolated { HotkeyMenuItem.shared?.capture(keyCode: keyCode, modifiers: modifiers) }
            return nil
        }
    }

    fileprivate func capture(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        let mods = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode != UInt16(kVK_Escape), !mods.isEmpty {
            HotkeyCenter.current = Hotkey(keyCode: keyCode, modifiers: mods.rawValue)
        }
        refreshTitle()
    }
}
