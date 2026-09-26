import XCTest
import AppKit
@testable import WindowSwitcher

@MainActor
final class SearchCommandTests: XCTestCase {
    func testEditingCommandsFollowCharactersInsteadOfANSIPositions() {
        let field = CommandSearchField()
        // Use non-QWERTY positions and a spy editor so the user's clipboard stays untouched.
        send(7, text: "c", to: field)
        send(8, text: "v", to: field)
        send(11, text: "x", to: field)
        send(6, text: "w", to: field) // Physical Z must not undo when it produces W.
        send(13, text: "z", to: field)
        send(13, text: "Z", flags: [.command, .shift], to: field)
        XCTAssertEqual(field.editor.actions, ["copy", "paste", "cut"])
        XCTAssertEqual(field.editor.history.actions, ["undo", "redo"])
    }

    func testNavigationPreservesAnActiveInputMethodComposition() {
        let field = CommandSearchField()
        field.editor.composing = true
        send(36, text: "\r", to: field)
        send(76, text: "\u{3}", to: field)
        send(53, text: "\u{1b}", to: field)
        send(48, text: "\t", flags: [], to: field)
        XCTAssertEqual(field.editor.inputKeys, [36, 76, 53, 48])
        XCTAssertTrue(field.editor.actions.isEmpty, "Let the input method handle its marked text first")
    }

    private func send(_ code: UInt16, text: String, flags: NSEvent.ModifierFlags = .command,
                      to field: NSSearchField) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: 0, context: nil, characters: text,
                                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        SearchFieldInput.route(event, to: field)
    }
}

@MainActor
private final class CommandSearchField: NSSearchField {
    let editor = CommandEditor()
    override func currentEditor() -> NSText? { editor }
}

@MainActor
private final class CommandEditor: NSTextView {
    var actions: [String] = []
    var inputKeys: [UInt16] = []
    var composing = false
    let history = CommandHistory()
    override var undoManager: UndoManager? { history }
    override func hasMarkedText() -> Bool { composing }
    override func keyDown(with event: NSEvent) { inputKeys.append(event.keyCode) }
    override func doCommand(by selector: Selector) { actions.append(NSStringFromSelector(selector)) }
    override func copy(_ sender: Any?) { actions.append("copy") }
    override func cut(_ sender: Any?) { actions.append("cut") }
    override func pasteAsPlainText(_ sender: Any?) { actions.append("paste") }
}

private final class CommandHistory: UndoManager {
    var actions: [String] = []
    override func undo() { actions.append("undo") }
    override func redo() { actions.append("redo") }
}
