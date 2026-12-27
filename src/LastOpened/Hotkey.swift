import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A global shortcut stored as a key code plus modifier flags.
public struct Hotkey: Codable, Equatable, Sendable {
    var keyCode: UInt16
    var modifiers: UInt

    /// Shift-Option-Space. Command-space, option-command-space, control-space
    /// and control-option-space are already taken on this Mac.
    public static let fallback = Hotkey(keyCode: UInt16(kVK_Space), modifiers: UInt(NSEvent.ModifierFlags([.shift, .option]).rawValue))

    public init(keyCode: UInt16, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    var carbonModifiers: UInt32 {
        var flags: UInt32 = 0
        let mods = NSEvent.ModifierFlags(rawValue: modifiers)
        if mods.contains(.command) { flags |= UInt32(cmdKey) }
        if mods.contains(.option) { flags |= UInt32(optionKey) }
        if mods.contains(.control) { flags |= UInt32(controlKey) }
        if mods.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    public var display: String {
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

/// The part of hotkey registration that does not touch Carbon, so tests can see a conflict.
public struct HotkeyRegistration: Equatable {
    public var registered: Bool
    public var saved: Hotkey
    public var message: String?

    public static func outcome(status: OSStatus, hotkey: Hotkey) -> HotkeyRegistration {
        if status == noErr {
            return HotkeyRegistration(registered: true, saved: hotkey, message: nil)
        }
        return HotkeyRegistration(
            registered: false,
            saved: hotkey,
            message: "快捷键 \(hotkey.display) 可能被旧版或其他应用占用，请点菜单栏「LastOpened !」改键或重试。"
        )
    }
}

/// Preserve a working shortcut until its replacement has been registered successfully.
struct ShortcutState {
    private(set) var active: Hotkey?
    private(set) var warning: String?

    mutating func request(_ key: Hotkey, register: (Hotkey) -> OSStatus) -> Bool {
        if active == key { warning = nil; return true }
        let outcome = HotkeyRegistration.outcome(status: register(key), hotkey: key)
        warning = outcome.message
        if outcome.registered { active = key }
        return outcome.registered
    }
}

@MainActor
enum HotkeyCenter {
    private static let defaultsKey = "showSearchHotkey"
    private static var reference: EventHotKeyRef?
    private static var handlerInstalled = false
    private static var state = ShortcutState()
    static var onPressed: (() -> Void)?
    static var active: Hotkey? { state.active }

    static var saved: Hotkey {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let value = try? JSONDecoder().decode(Hotkey.self, from: data) else { return .fallback }
        return value
    }

    static func register(_ key: Hotkey, save: Bool) -> String? {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                let code = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard code == noErr, id.signature == 0x4653_3230, id.id == 1 else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { HotkeyCenter.onPressed?() }
                return noErr
            }, 1, &spec, nil, nil)
            guard status == noErr else { return "无法接收快捷键，请从菜单栏显示搜索或重试。" }
            handlerInstalled = true
        }
        let success = state.request(key) { value in
            var candidate: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(value.keyCode), value.carbonModifiers,
                EventHotKeyID(signature: 0x4653_3230, id: 1), GetApplicationEventTarget(),
                UInt32(kEventHotKeyExclusive), &candidate)
            guard status == noErr, let candidate else { return status == noErr ? OSStatus(paramErr) : status }
            if let reference { UnregisterEventHotKey(reference) }
            reference = candidate
            return noErr
        }
        if success, save, let data = try? JSONEncoder().encode(key) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        return state.warning
    }
}
