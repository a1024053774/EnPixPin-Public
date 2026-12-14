import AppKit
import Carbon.HIToolbox

struct Hotkey: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32

    static func parse(_ text: String) -> Hotkey? {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last, !key.isEmpty else { return nil }
        var modifiers: UInt32 = 0
        for part in parts.dropLast() {
            switch part {
            case "ctrl", "control", "⌃": modifiers |= UInt32(controlKey)
            case "option", "alt", "opt", "⌥": modifiers |= UInt32(optionKey)
            case "shift", "⇧": modifiers |= UInt32(shiftKey)
            case "cmd", "command", "⌘": modifiers |= UInt32(cmdKey)
            default: return nil
            }
        }
        guard let keyCode = keyCode(for: key) else { return nil }
        return Hotkey(keyCode: keyCode, modifiers: modifiers)
    }

    var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += keyName
        return result
    }

    var storageString: String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("ctrl") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("cmd") }
        parts.append(keyName.lowercased())
        return parts.joined(separator: "+")
    }

    var isSystemReserved: Bool {
        let command = modifiers & UInt32(cmdKey) != 0
        let control = modifiers & UInt32(controlKey) != 0
        let shift = modifiers & UInt32(shiftKey) != 0
        if command && keyCode == 49 { return true }
        if command && keyCode == 48 { return true }
        if control && keyCode == 49 { return true }
        if command && shift && [20, 21, 23].contains(keyCode) { return true }
        if control && [123, 124, 125, 126].contains(keyCode) { return true }
        return false
    }

    private static let special: [UInt32: String] = [
        24: "=", 27: "-", 30: "]", 33: "[", 41: ";", 43: ",", 44: "/", 47: ".",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private var keyName: String {
        if let key = Self.special[keyCode] { return key }
        switch keyCode {
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 29: return "0"
        case 50: return "`"
        case 36: return "return"
        case 53: return "escape"
        default:
            let letters: [UInt32: String] = [
                0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
                11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u",
                34: "i", 35: "p", 37: "l", 38: "j", 40: "k", 45: "n", 46: "m",
                123: "left", 124: "right", 125: "down", 126: "up", 49: "space", 48: "tab"
            ]
            return letters[keyCode] ?? "key\(keyCode)"
        }
    }

    private static func keyCode(for key: String) -> UInt32? {
        let table: [String: UInt32] = [
            "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
            "`": 50, "return": 36, "enter": 36, "escape": 53, "esc": 53,
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
            "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
            "space": 49, "tab": 48, "left": 123, "right": 124, "down": 125, "up": 126
        ]
        return table[key] ?? special.first { $0.value.lowercased() == key }?.key
    }
}

enum HotkeyAction: String, CaseIterable {
    case capture
    case customCapture
    case captureCopy
    case pin
    case restore
    case switchPinGroup
    case closeAllPins
    case toggleAllPins
    case pinSelectedFile
    case colorPicker

    var title: String {
        switch self {
        case .capture: "Screenshot"
        case .customCapture: "Custom screenshot"
        case .captureCopy: "Screenshot and copy"
        case .pin: "Pin"
        case .restore: "Restore last closed"
        case .switchPinGroup: "Switch pin group"
        case .closeAllPins: "Close all pin windows"
        case .toggleAllPins: "Hide/Show all pin windows"
        case .pinSelectedFile: "Pin selected file"
        case .colorPicker: "Pick color"
        }
    }

    var defaultHotkey: String {
        switch self {
        case .capture: "ctrl+1"
        case .customCapture: "option+1"
        case .captureCopy: "ctrl+option+1"
        case .pin: "ctrl+2"
        case .restore: "ctrl+3"
        case .switchPinGroup: "ctrl+`"
        case .closeAllPins: "option+2"
        case .toggleAllPins: ""
        case .pinSelectedFile: "option+`"
        case .colorPicker: ""
        }
    }
}

struct HotkeyRegistrationError: Error, CustomStringConvertible {
    let action: HotkeyAction
    let status: OSStatus
    var description: String {
        String(format: L("Could not register %@ (OSStatus %d). The shortcut may already be in use."), L(action.title), status)
    }
}

@MainActor
final class HotkeyManager {
    private var hotkeys: [UInt32: (HotkeyAction, EventHotKeyRef)] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var eventHandler: EventHandlerRef?
    private var nextHotkeyID: UInt32 = 1
    var shortcutsDisabled = false

    func installIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotkeyID = EventHotKeyID()
            let status = GetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)
            guard status == noErr else { return status }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in manager.perform(id: hotkeyID.id) }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    func register(_ bindings: [HotkeyAction: Hotkey], handlers: [HotkeyAction: () -> Void]) -> [HotkeyRegistrationError] {
        unregisterAll()
        installIfNeeded()
        self.handlers = [:]
        var errors: [HotkeyRegistrationError] = []
        for (action, hotkey) in bindings {
            let id = nextHotkeyID
            nextHotkeyID += 1
            var ref: EventHotKeyRef?
            let hotkeyID = EventHotKeyID(signature: OSType(0x45505031), id: id)
            let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, hotkeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                hotkeys[id] = (action, ref)
                if let handler = handlers[action] { self.handlers[id] = handler }
            } else {
                errors.append(HotkeyRegistrationError(action: action, status: status))
            }
        }
        return errors
    }

    func unregisterAll() {
        for (_, pair) in hotkeys { UnregisterEventHotKey(pair.1) }
        hotkeys.removeAll()
        handlers.removeAll()
    }

    private func perform(id: UInt32) {
        guard !shortcutsDisabled else { return }
        handlers[id]?()
    }
}
