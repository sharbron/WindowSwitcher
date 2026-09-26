import XCTest
import SwiftUI
@testable import WindowSwitcher

@MainActor
final class NativeSearchTests: XCTestCase {
    func testNativeEditingSupportsPunctuationSelectionAndCursorMovement() throws {
        let context = SearchContext()
        defer { context.window.close() }
        context.send(0, text: "Budget-2026.xlsx")
        XCTAssertEqual(context.field.stringValue, "Budget-2026.xlsx")
        context.send(0, text: "a", flags: .command)
        context.send(0, text: "Report")
        XCTAssertEqual(context.field.stringValue, "Report")
        context.send(123, text: "\u{f702}")
        context.send(51, text: "\u{7f}")
        XCTAssertEqual(context.field.stringValue, "Repot", "Left arrow must move the editing caret")
        XCTAssertEqual(context.latestQuery, "Repot")
        XCTAssertTrue(context.navigation.isEmpty)
    }

    func testFieldRoutesTabArrowAndEnterThroughItsDelegate() {
        let context = SearchContext()
        defer { context.window.close() }
        context.send(48, text: "\t")
        context.send(48, text: "\t", flags: .shift)
        context.send(125, text: "\u{f701}")
        context.send(126, text: "\u{f700}")
        context.send(36, text: "\r")
        XCTAssertEqual(context.navigation, [false, true, false, true])
        XCTAssertEqual(context.activations, 1)
        context.send(53, text: "\u{1b}")
        XCTAssertEqual(context.cancellations, 1)
    }

    func testClearButtonUpdatesTheQuery() {
        let context = SearchContext()
        defer { context.window.close() }
        context.send(0, text: "Documents")
        let cell = context.field.cell as? NSSearchFieldCell
        cell?.cancelButtonCell?.performClick(context.field)
        XCTAssertEqual(context.field.stringValue, "")
        XCTAssertEqual(context.latestQuery, "")
    }

    func testCommandHeldEnterAndEscapeReachTheNativeFieldDelegate() async {
        let context = SearchContext()
        defer { context.window.close() }
        XCTAssertNotNil(context.field.currentEditor())
        let monitor = KeyboardMonitor()
        monitor.isShowingSwitcher = true
        monitor.pinSearch()
        monitor.setNativeSearchReady(true)
        monitor.onSearchKeyEvent = { event in
            if let nativeEvent = NSEvent(cgEvent: event) {
                SearchFieldInput.route(nativeEvent, to: context.field)
            }
        }

        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(36, text: "\r")))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.activations, 1)
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(76, text: "\u{3}")))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.activations, 2, "Keypad Enter must also activate while Command is held")
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(53, text: "\u{1b}")))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.cancellations, 1)
    }

    func testSelectAllUsesTheActiveKeyboardLayout() {
        let context = SearchContext()
        defer { context.window.close() }
        context.send(0, text: "Budget")
        context.send(12, text: "a", flags: .command) // A is at the ANSI Q position on AZERTY.
        context.send(0, text: "Report")
        XCTAssertEqual(context.field.stringValue, "Report")
        context.send(0, text: "q", flags: .command) // The ANSI A position must not select all.
        context.send(0, text: "!")
        XCTAssertEqual(context.field.stringValue, "Report!")
        XCTAssertEqual(context.latestQuery, "Report!")
    }

    func testNativeEditorRoutingKeepsCommandNumberAndReleaseBehavior() async {
        let monitor = KeyboardMonitor()
        monitor.isShowingSwitcher = true
        monitor.pinSearch()
        monitor.setNativeSearchReady(true)
        var editorKeys: [Int64] = []
        var jumps: [Int] = []
        var released = false
        monitor.onSearchKeyEvent = { editorKeys.append($0.getIntegerValueField(.keyboardEventKeycode)) }
        monitor.onNumberPressed = { jumps.append($0) }
        monitor.onCmdReleased = { released = true }
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(0, flags: [], text: "a"))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(123, flags: []))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(9, text: "v"))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(19))
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(editorKeys, [0, 123, 9])
        XCTAssertEqual(jumps, [1])
        XCTAssertFalse(released)
        monitor.isShowingSwitcher = false
        monitor.isShowingSwitcher = true
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(0, text: "a"))
        await drainKeyboardCallbacks()
        XCTAssertEqual(editorKeys.count, 3, "Closing the panel must reset editor routing")
    }

    func testDisplayPlacementUsesWindowOverlapAndConvertsDesktopCoordinates() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900),
                       CGRect(x: 1440, y: 200, width: 1920, height: 1080)]
        let cgWindow = CGRect(x: 1500, y: -100, width: 800, height: 600)
        let converted = SwitcherPlacement.appKitBounds(cgWindow, primaryHeight: 900)
        XCTAssertEqual(converted, CGRect(x: 1500, y: 400, width: 800, height: 600))
        XCTAssertEqual(SwitcherPlacement.bestScreenIndex(for: converted, frames: screens), 1)
        XCTAssertEqual(SwitcherPlacement.bestScreenIndex(
            for: CGRect(x: 1200, y: 300, width: 800, height: 500), frames: screens), 1)
        XCTAssertNil(SwitcherPlacement.bestScreenIndex(for: converted, frames: []))
    }

    func testNativeMenusAndVoiceOverKeepTheirOwnKeyboardEvents() {
        let monitor = KeyboardMonitor()
        monitor.isShowingSwitcher = true
        monitor.pinSearch()
        monitor.setNativeSearchReady(true)
        let menuKey = keyEvent(53, flags: [])
        monitor.setMenuTracking(true)
        XCTAssertNotNil(monitor.handleEvent(type: .keyDown, event: menuKey))
        withExtendedLifetime(menuKey) {}
        XCTAssertTrue(monitor.isShowingSwitcher)
        monitor.setMenuTracking(false)
        let voiceOverKey = keyEvent(124, flags: [.maskControl, .maskAlternate])
        XCTAssertNotNil(monitor.handleEvent(type: .keyDown, event: voiceOverKey))
        withExtendedLifetime(voiceOverKey) {}
    }
}

@MainActor
private final class SearchContext {
    let window: SwitcherWindow
    let field = NSSearchField(frame: NSRect(x: 20, y: 20, width: 360, height: 28))
    var delegate: SwitcherSearchField.Coordinator?
    var latestQuery = ""
    var navigation: [Bool] = []
    var activations = 0
    var cancellations = 0

    init() {
        _ = NSApplication.shared
        window = SwitcherWindow()
        window.setContentSize(NSSize(width: 400, height: 70))
        let parent = SwitcherSearchField(
            query: "", onChange: { [weak self] in self?.latestQuery = $0 }, onReady: { _ in },
            onNavigate: { [weak self] in self?.navigation.append($0) },
            onActivate: { [weak self] in self?.activations += 1 },
            onCancel: { [weak self] in self?.cancellations += 1 }
        )
        delegate = parent.makeCoordinator()
        field.delegate = delegate
        field.sendsSearchStringImmediately = true
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
    }

    func send(_ code: UInt16, text: String, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: window.windowNumber, context: nil, characters: text,
                                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        SearchFieldInput.route(event, to: field)
    }
}
