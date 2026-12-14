import AppKit

///
/// when the user rebinds an action, incoming key events are translated back to the default
/// keycode before the existing logic runs. Bindings persist as `builtin.<action>` keys in
/// the format keycode or keycode+modifiers (e.g. "18", "18+shift").
enum BuiltinShortcuts {

    enum Scope: String {
        case pin
        case capture
        case annotation
    }

    struct Action {
        let scope: Scope
        let name: String
        let defaultKeyCode: UInt16
        let defaultModifiers: NSEvent.ModifierFlags
    }

    static let actions: [Action] = [
        // pin scope
        Action(scope: .pin, name: "close", defaultKeyCode: 53, defaultModifiers: []),
        Action(scope: .pin, name: "destroy", defaultKeyCode: 2, defaultModifiers: .command),
        Action(scope: .pin, name: "copyImage", defaultKeyCode: 8, defaultModifiers: .command),
        Action(scope: .pin, name: "copyAllText", defaultKeyCode: 8, defaultModifiers: .shift),
        Action(scope: .pin, name: "textSelectable", defaultKeyCode: 14, defaultModifiers: []),
        Action(scope: .pin, name: "documentRecognition", defaultKeyCode: 14, defaultModifiers: .shift),
        Action(scope: .pin, name: "qrRecognition", defaultKeyCode: 2, defaultModifiers: .shift),
        Action(scope: .pin, name: "translateImage", defaultKeyCode: 17, defaultModifiers: .shift),
        Action(scope: .pin, name: "rotateRight", defaultKeyCode: 18, defaultModifiers: []),
        Action(scope: .pin, name: "rotateLeft", defaultKeyCode: 19, defaultModifiers: []),
        Action(scope: .pin, name: "flipHorizontal", defaultKeyCode: 20, defaultModifiers: []),
        Action(scope: .pin, name: "flipVertical", defaultKeyCode: 21, defaultModifiers: []),
        Action(scope: .pin, name: "grayscale", defaultKeyCode: 23, defaultModifiers: []),
        Action(scope: .pin, name: "reverseColor", defaultKeyCode: 22, defaultModifiers: []),
        Action(scope: .pin, name: "resetProcessing", defaultKeyCode: 29, defaultModifiers: []),
        Action(scope: .pin, name: "opacityUp", defaultKeyCode: 30, defaultModifiers: []),
        Action(scope: .pin, name: "opacityDown", defaultKeyCode: 33, defaultModifiers: []),
        Action(scope: .pin, name: "mark", defaultKeyCode: 49, defaultModifiers: []),
        Action(scope: .pin, name: "thumbnailMode", defaultKeyCode: 15, defaultModifiers: []),
        Action(scope: .pin, name: "windowOnTop", defaultKeyCode: 17, defaultModifiers: []),
        Action(scope: .pin, name: "lock", defaultKeyCode: 37, defaultModifiers: []),
        Action(scope: .pin, name: "windowShade", defaultKeyCode: 16, defaultModifiers: []),
        Action(scope: .pin, name: "hideOtherPins", defaultKeyCode: 9, defaultModifiers: []),
        // capture scope
        Action(scope: .capture, name: "close", defaultKeyCode: 53, defaultModifiers: []),
        Action(scope: .capture, name: "copyAndClose", defaultKeyCode: 8, defaultModifiers: .command),
        Action(scope: .capture, name: "save", defaultKeyCode: 1, defaultModifiers: .command),
        Action(scope: .capture, name: "quickSave", defaultKeyCode: 1, defaultModifiers: [.command, .shift]),
        Action(scope: .capture, name: "print", defaultKeyCode: 35, defaultModifiers: .command),
        Action(scope: .capture, name: "detectTextCopy", defaultKeyCode: 8, defaultModifiers: .shift),
        Action(scope: .capture, name: "undoMark", defaultKeyCode: 6, defaultModifiers: .command),
        Action(scope: .capture, name: "redoMark", defaultKeyCode: 16, defaultModifiers: .command),
        Action(scope: .capture, name: "longshot", defaultKeyCode: 37, defaultModifiers: []),
        Action(scope: .capture, name: "record", defaultKeyCode: 5, defaultModifiers: []),
        Action(scope: .capture, name: "pin", defaultKeyCode: 17, defaultModifiers: .command),
        Action(scope: .capture, name: "clearMarks", defaultKeyCode: 6, defaultModifiers: [.command, .shift]),
        Action(scope: .capture, name: "reoperate", defaultKeyCode: 14, defaultModifiers: .command),
        Action(scope: .capture, name: "copyColor", defaultKeyCode: 8, defaultModifiers: []),
        Action(scope: .capture, name: "copyCoordinates", defaultKeyCode: 8, defaultModifiers: .option),
        Action(scope: .capture, name: "translate", defaultKeyCode: 12, defaultModifiers: .option),
        Action(scope: .capture, name: "scanQR", defaultKeyCode: 12, defaultModifiers: []),
        Action(scope: .capture, name: "refresh", defaultKeyCode: 96, defaultModifiers: []),
        // annotation scope
        Action(scope: .annotation, name: "geometry", defaultKeyCode: 18, defaultModifiers: .shift),
        Action(scope: .annotation, name: "brokenLine", defaultKeyCode: 19, defaultModifiers: .shift),
        Action(scope: .annotation, name: "arrow", defaultKeyCode: 20, defaultModifiers: .shift),
        Action(scope: .annotation, name: "serialNumber", defaultKeyCode: 21, defaultModifiers: .shift),
        Action(scope: .annotation, name: "pencil", defaultKeyCode: 23, defaultModifiers: .shift),
        Action(scope: .annotation, name: "highlighter", defaultKeyCode: 22, defaultModifiers: .shift),
        Action(scope: .annotation, name: "mosaic", defaultKeyCode: 26, defaultModifiers: .shift),
        Action(scope: .annotation, name: "text", defaultKeyCode: 28, defaultModifiers: .shift),
        Action(scope: .annotation, name: "eraser", defaultKeyCode: 25, defaultModifiers: .shift),
        Action(scope: .annotation, name: "spotlight", defaultKeyCode: 29, defaultModifiers: .shift),
        Action(scope: .annotation, name: "watermark", defaultKeyCode: 27, defaultModifiers: .shift),
        Action(scope: .annotation, name: "magnifier", defaultKeyCode: 24, defaultModifiers: .shift),
        Action(scope: .annotation, name: "autoMosaic", defaultKeyCode: 33, defaultModifiers: .shift),
    ]

    nonisolated(unsafe) private static let defaults = UserDefaults.standard

    private static func storageKey(_ action: Action) -> String {
        "builtin.\(action.scope.rawValue).\(action.name)"
    }

    static func keyString(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> String {
        var result = "\(keyCode)"
        if modifiers.contains(.shift) { result += "+shift" }
        if modifiers.contains(.option) { result += "+option" }
        if modifiers.contains(.command) { result += "+command" }
        if modifiers.contains(.control) { result += "+control" }
        return result
    }

    static func binding(for action: Action) -> String {
        defaults.string(forKey: storageKey(action)) ?? keyString(keyCode: action.defaultKeyCode, modifiers: action.defaultModifiers)
    }

    static func setBinding(_ value: String, for action: Action) {
        if value.isEmpty || value == keyString(keyCode: action.defaultKeyCode, modifiers: action.defaultModifiers) {
            defaults.removeObject(forKey: storageKey(action))
        } else {
            defaults.set(value, forKey: storageKey(action))
        }
    }

    private static func parse(_ value: String) -> (UInt16, NSEvent.ModifierFlags)? {
        let parts = value.split(separator: "+").map { String($0) }
        guard let first = parts.first, let keyCode = UInt16(first) else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        if parts.contains("shift") { modifiers.insert(.shift) }
        if parts.contains("option") { modifiers.insert(.option) }
        if parts.contains("command") { modifiers.insert(.command) }
        if parts.contains("control") { modifiers.insert(.control) }
        return (keyCode, modifiers)
    }

    /// Builds the reverse map for a scope: custom-pressed "keycode+modifiers" -> default
    /// "keycode+modifiers" the handlers expect.
    private static func reverseMap(scope: Scope) -> [String: String] {
        var map: [String: String] = [:]
        for action in actions where action.scope == scope {
            let bound = binding(for: action)
            let defaultKey = keyString(keyCode: action.defaultKeyCode, modifiers: action.defaultModifiers)
            if bound != defaultKey {
                map[bound] = defaultKey
            }
        }
        return map
    }

    /// Translates an incoming event through the user's bindings for the scope.
    /// Returns nil when no remap applies. A rebound action's default key is suppressed
    /// (mapped to a dead keycode) so the customization replaces rather than duplicates.
    static func remappedKeyCode(scope: Scope, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> (UInt16, NSEvent.ModifierFlags)? {
        let pressed = keyString(keyCode: keyCode, modifiers: modifiers)
        let map = reverseMap(scope: scope)
        if let target = map[pressed], let parsed = parse(target) {
            return parsed
        }
        // suppression: the default key of a rebound action no longer fires
        for action in actions where action.scope == scope {
            let defaultKey = keyString(keyCode: action.defaultKeyCode, modifiers: action.defaultModifiers)
            if pressed == defaultKey, binding(for: action) != defaultKey {
                return (UInt16.max, modifiers)
            }
        }
        return nil
    }

    /// Rebindable copy of an event when a custom binding matches, else the original event.
    static func remap(_ event: NSEvent, scope: Scope) -> NSEvent {
        let modifiers = event.modifierFlags.intersection([.shift, .option, .command, .control])
        guard let (newKeyCode, newModifiers) = remappedKeyCode(scope: scope, keyCode: event.keyCode, modifiers: modifiers),
              let copy = NSEvent.keyEvent(
                with: .keyDown,
                location: event.locationInWindow,
                modifierFlags: newModifiers,
                timestamp: event.timestamp,
                windowNumber: event.windowNumber,
                context: nil,
                characters: event.characters ?? "",
                charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
                isARepeat: event.isARepeat,
                keyCode: newKeyCode
              ) else { return event }
        return copy
    }
}
