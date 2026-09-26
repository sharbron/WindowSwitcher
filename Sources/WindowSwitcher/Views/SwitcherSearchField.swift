import SwiftUI
import AppKit

/// The AppKit field supplies native selection, clear button, text input and editing behavior.
struct SwitcherSearchField: NSViewRepresentable {
    let query: String
    let onChange: (String) -> Void
    let onReady: (NSSearchField) -> Void
    let onNavigate: (Bool) -> Void
    let onActivate: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> ReadySearchField {
        let field = ReadySearchField()
        field.placeholderString = "Search windows and apps"
        field.font = .systemFont(ofSize: 13)
        field.controlSize = .regular
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.focusRingType = .default
        field.setAccessibilityLabel("Search windows and apps")
        field.delegate = context.coordinator
        field.onReady = onReady
        return field
    }

    func updateNSView(_ field: ReadySearchField, context: Context) {
        context.coordinator.parent = self
        field.onReady = onReady
        // Don't reset the field editor's selection on a thumbnail refresh or cursor movement.
        if field.stringValue != query { field.stringValue = query }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SwitcherSearchField
        init(parent: SwitcherSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.onChange(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.moveDown(_:)):
                parent.onNavigate(false)
            case #selector(NSResponder.insertBacktab(_:)), #selector(NSResponder.moveUp(_:)):
                parent.onNavigate(true)
            case #selector(NSResponder.insertNewline(_:)):
                parent.onActivate()
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
            default:
                return false
            }
            return true
        }
    }
}

final class ReadySearchField: NSSearchField {
    var onReady: ((NSSearchField) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.onReady?(self)
        }
    }
}

enum SearchFieldInput {
    /// The event tap owns these keystrokes. Deliver them only to our editor, never the app beneath it.
    static func route(_ event: NSEvent, to field: NSSearchField) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        if let selector = navigationCommand(for: event) {
            if editor.hasMarkedText() {
                editor.keyDown(with: event)
            } else {
                editor.doCommand(by: selector)
            }
            return
        }
        if event.modifierFlags.contains(.command) {
            routeCommand(event, to: editor)
        } else {
            editor.keyDown(with: event)
        }
    }

    private static func navigationCommand(for event: NSEvent) -> Selector? {
        switch event.keyCode {
        case 48:
            return event.modifierFlags.contains(.shift)
                ? #selector(NSResponder.insertBacktab(_:)) : #selector(NSResponder.insertTab(_:))
        case 36, 76: return #selector(NSResponder.insertNewline(_:))
        case 53: return #selector(NSResponder.cancelOperation(_:))
        default: return nil
        }
    }

    private static func routeCommand(_ event: NSEvent, to editor: NSTextView) {
        // Letter shortcuts follow the active layout (including Shift+Z for redo), while
        // navigation keys retain their physical codes. Never use ANSI letter positions.
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "z":
            if event.modifierFlags.contains(.shift) {
                editor.undoManager?.redo()
            } else {
                editor.undoManager?.undo()
            }
        case "x": editor.cut(nil)
        case "c": editor.copy(nil)
        case "v": editor.pasteAsPlainText(nil)
        default:
            switch event.keyCode {
            case 51: editor.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
            case 123, 124: editor.keyDown(with: event)
            default: break
            }
        }
    }
}
