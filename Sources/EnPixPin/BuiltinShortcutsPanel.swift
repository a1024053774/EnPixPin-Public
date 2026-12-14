import AppKit

extension BuiltinShortcuts.Action {
    var displayName: String {
        let category: String = switch scope {
        case .capture: L("Capture")
        case .annotation: L("Annotation")
        case .pin: L("Pin")
        }
        let label: String = switch name {
        case "close": L("Close")
        case "destroy": L("Delete permanently")
        case "copyImage": L("Copy image")
        case "copyAllText": L("Copy all text")
        case "textSelectable": L("Select text")
        case "documentRecognition": L("Recognize document")
        case "qrRecognition": L("Scan QR")
        case "translateImage": L("Translate image")
        case "rotateRight": L("Rotate right")
        case "rotateLeft": L("Rotate left")
        case "flipHorizontal": L("Flip horizontally")
        case "flipVertical": L("Flip vertically")
        case "grayscale": L("Grayscale")
        case "reverseColor": L("Invert colors")
        case "resetProcessing": L("Reset image effects")
        case "opacityUp": L("Increase opacity")
        case "opacityDown": L("Decrease opacity")
        case "mark": L("Annotate")
        case "thumbnailMode": L("Thumbnail")
        case "windowOnTop": L("Keep on top")
        case "lock": L("Lock")
        case "windowShade": L("Collapse window")
        case "hideOtherPins": L("Hide other pins")
        case "copyAndClose": L("Copy and close")
        case "save": L("Save")
        case "quickSave": L("Quick save")
        case "print": L("Print")
        case "detectTextCopy": L("Extract Text")
        case "undoMark": L("Undo mark")
        case "redoMark": L("Redo mark")
        case "longshot": L("Scrolling")
        case "record": L("Record")
        case "pin": L("Pin")
        case "geometry": L("Geometry")
        case "brokenLine": L("Broken line")
        case "arrow": L("Arrow")
        case "serialNumber": L("Serial")
        case "pencil": L("Pencil")
        case "highlighter": L("Highlighter")
        case "mosaic": L("Mosaic")
        case "text": L("Text")
        case "eraser": L("Eraser")
        case "clearMarks": L("Clear all marks")
        case "reoperate": L("Toggle editing existing marks")
        case "copyColor": L("Copy color")
        case "copyCoordinates": L("Copy coordinates")
        case "translate": L("Translate")
        case "scanQR": L("Scan QR")
        case "refresh": L("Refresh screenshot")
        case "spotlight": L("Spotlight")
        case "watermark": L("Watermark")
        case "magnifier": L("Magnifier")
        case "autoMosaic": L("Auto mosaic")
        default: name
        }
        return category + "  ·  " + label
    }

    var displayBinding: String {
        let parts = BuiltinShortcuts.binding(for: self).components(separatedBy: "+")
        guard let code = UInt32(parts[0]) else { return "" }
        let symbol = [UInt32(30): "]", 33: "[", 53: "Esc", 36: "↩", 49: L("Space"), 48: "⇥", 51: "⌫",
                      123: "←", 124: "→", 125: "↓", 126: "↑"][code]
        let modifiers = [("control","⌃"), ("option","⌥"), ("shift","⇧"), ("command","⌘")]
        return modifiers.filter { parts.contains($0.0) }.map { $0.1 }.joined()
            + (symbol ?? Hotkey(keyCode: code, modifiers: 0).displayString.uppercased())
    }
}

/// recorded as the binding (escape cancels). Bindings retain the original storage format.
@MainActor
final class KeyCaptureField: NSButton {
    var onArm: ((KeyCaptureField) -> Void)?
    private(set) var armed = false

    func arm() {
        armed = true
        title = L("Press keys…")
        onArm?(self)
    }

    func disarm(display: String) {
        armed = false
        title = display
    }
}

@MainActor
final class BuiltinShortcutsPanel: NSObject {
    private var window: NSWindow?
    private var fields: [String: KeyCaptureField] = [:]
    private weak var armedField: KeyCaptureField?
    private var localMonitor: Any?
    private var errorLabel: NSTextField?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let rows = BuiltinShortcuts.actions
        let rowHeight: CGFloat = 34
        let height = rowHeight * CGFloat(rows.count) + 76
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 520, height: min(height, 640)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("Built-in Shortcuts")
        window.center()
        window.delegate = self
        window.isReleasedWhenClosed = false

        let scroll = NSScrollView(frame: CGRect(x: 12, y: 94, width: 496, height: min(height, 640) - 106))
        scroll.hasVerticalScroller = true
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 480, height: rowHeight * CGFloat(rows.count) + 8))

        for (index, action) in rows.enumerated() {
            let y = rowHeight * CGFloat(rows.count - index - 1) + 4
            let label = NSTextField(labelWithString: action.displayName)
            label.frame = CGRect(x: 8, y: y + 3, width: 250, height: 18)
            label.font = NSFont.systemFont(ofSize: 12)
            content.addSubview(label)

            let field = KeyCaptureField(frame: CGRect(x: 268, y: y - 1, width: 130, height: 24))
            field.title = action.displayBinding
            field.bezelStyle = .rounded
            field.identifier = NSUserInterfaceItemIdentifier("builtin.\(action.scope.rawValue).\(action.name)")
            field.setAccessibilityLabel("builtin.\(action.scope.rawValue).\(action.name)")
            field.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            field.target = self
            field.action = #selector(fieldClicked(_:))
            field.onArm = { [weak self] field in self?.startCapture(field) }
            fields["\(action.scope.rawValue).\(action.name)"] = field
            content.addSubview(field)

            let reset = NSButton(title: L("Reset"), target: self, action: #selector(resetRow(_:)))
            reset.frame = CGRect(x: 406, y: y - 1, width: 66, height: 24)
            reset.bezelStyle = .rounded
            reset.identifier = field.identifier
            reset.font = NSFont.systemFont(ofSize: 11)
            content.addSubview(reset)
        }
        scroll.documentView = content
        content.scroll(.init(x: 0, y: content.bounds.height - scroll.contentSize.height))
        window.contentView?.addSubview(scroll)

        let hint = NSTextField(wrappingLabelWithString: L("These keys act only inside their own surface — capture scope while the screenshot overlay is open, pin scope when a pin window is focused, annotation scope while marking. Click a field and press the new key combination; escape cancels."))
        hint.frame = CGRect(x: 14, y: 40, width: 490, height: 49)
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        window.contentView?.addSubview(hint)

        let error = NSTextField(labelWithString: "")
        error.frame = CGRect(x: 14, y: 14, width: 394, height: 18)
        error.font = NSFont.systemFont(ofSize: 12)
        error.textColor = .systemRed
        errorLabel = error
        window.contentView?.addSubview(error)

        let resetAll = NSButton(title: L("Reset All"), target: self, action: #selector(resetAllRows))
        resetAll.frame = CGRect(x: 414, y: 12, width: 90, height: 24)
        resetAll.bezelStyle = .rounded
        window.contentView?.addSubview(resetAll)

        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func fieldClicked(_ sender: NSButton) {
        guard let field = sender as? KeyCaptureField else { return }
        field.arm()
    }


    private func handleCapturedKey(_ event: NSEvent, field: KeyCaptureField) {
        if event.keyCode == 53 { // escape cancels
            finishCapture(field, rejected: true)
            return
        }
        guard let id = field.identifier?.rawValue else {
            finishCapture(field, rejected: true)
            return
        }
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count == 3,
              let scope = BuiltinShortcuts.Scope(rawValue: parts[1]),
              let action = BuiltinShortcuts.actions.first(where: { $0.scope == scope && $0.name == parts[2] }) else {
            finishCapture(field, rejected: true)
            return
        }
        let modifiers = event.modifierFlags.intersection([.shift, .option, .command, .control])
        let captured = BuiltinShortcuts.keyString(keyCode: event.keyCode, modifiers: modifiers)
        // The six mode keys are reserved in both capture and annotation.
        if scope != .pin {
            let modeKey = modifiers.isEmpty && [18, 19, 20, 21, 23, 22].contains(event.keyCode)
            if modeKey {
                showError(L("Already used by") + " " + L("Capture modes"))
                finishCapture(field, rejected: true)
                return
            }
        }
        let conflict = BuiltinShortcuts.actions.first(where: {
            ($0.scope == .pin) == (scope == .pin) && $0.name != action.name && BuiltinShortcuts.binding(for: $0) == captured
        })
        if let conflict {
            showError(L("Already used by") + " " + conflict.displayName)
            finishCapture(field, rejected: true)
            return
        }
        BuiltinShortcuts.setBinding(captured, for: action)
        finishCapture(field, rejected: false)
    }

    private func startCapture(_ field: KeyCaptureField) {
        guard armedField !== field else { return }
        cancelCapture()
        armedField = field
        errorLabel?.stringValue = ""
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleCapturedKey(event, field: field)
            return nil
        }
    }

    private func showError(_ text: String) {
        errorLabel?.stringValue = text
    }

    private func finishCapture(_ field: KeyCaptureField, rejected: Bool) {
        guard let id = field.identifier?.rawValue else { return }
        let parts = id.split(separator: ".").map(String.init)
        if parts.count == 3,
           let scope = BuiltinShortcuts.Scope(rawValue: parts[1]),
           let action = BuiltinShortcuts.actions.first(where: { $0.scope == scope && $0.name == parts[2] }) {
            field.disarm(display: action.displayBinding)
        }
        armedField = nil
        stopCapture()
    }

    fileprivate func cancelCapture() {
        if let armedField { finishCapture(armedField, rejected: true) }
    }

    private func stopCapture() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    @objc private func resetRow(_ sender: NSButton) {
        cancelCapture()
        guard let id = sender.identifier?.rawValue else { return }
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count == 3,
              let scope = BuiltinShortcuts.Scope(rawValue: parts[1]),
              let action = BuiltinShortcuts.actions.first(where: { $0.scope == scope && $0.name == parts[2] }) else { return }
        BuiltinShortcuts.setBinding("", for: action)
        fields["\(scope.rawValue).\(action.name)"]?.disarm(display: action.displayBinding)
    }

    @objc private func resetAllRows() {
        cancelCapture()
        for action in BuiltinShortcuts.actions {
            BuiltinShortcuts.setBinding("", for: action)
        }
        for (key, field) in fields {
            let parts = key.split(separator: ".").map(String.init)
            if parts.count == 2,
               let scope = BuiltinShortcuts.Scope(rawValue: parts[0]),
               let action = BuiltinShortcuts.actions.first(where: { $0.scope == scope && $0.name == parts[1] }) {
                field.disarm(display: action.displayBinding)
            }
        }
    }
}


extension BuiltinShortcutsPanel: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { cancelCapture() }
}
