import XCTest
import Cocoa
@testable import WindowSwitcher

@MainActor
final class KeyboardRoutingTests: XCTestCase {
    func testSearchAndDeleteWhileCommandIsHeld() async {
        let monitor = KeyboardMonitor()
        var events: [String] = []
        monitor.onCmdTabPressed = { events.append("open") }
        monitor.onCharacterTyped = { events.append($0) }
        monitor.onBackspacePressed = { events.append("delete") }
        monitor.onCmdReleased = { events.append("commit") }

        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(48)))
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(0, text: "a")))
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(51)))
        // The release commits but still reaches the target app, so Command is not left stuck.
        let release = keyEvent(55, flags: [])
        let passed = monitor.handleEvent(type: .flagsChanged, event: release)?.takeUnretainedValue()
        XCTAssertTrue(passed === release)
        await drainKeyboardCallbacks()

        XCTAssertEqual(events, ["open", "a", "delete", "commit"])
        XCTAssertFalse(monitor.isShowingSwitcher)
    }

    func testReverseOpensBeforeCyclingInEitherDirection() async {
        let monitor = KeyboardMonitor()
        var events: [String] = []
        monitor.onCmdShiftTabPressed = { events.append("open backwards") }
        monitor.onShiftTabPressed = { events.append("previous") }
        monitor.onTabPressed = { events.append("next") }

        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48, flags: [.maskCommand, .maskShift]))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48, flags: [.maskCommand, .maskShift]))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        XCTAssertEqual(events, ["open backwards", "previous", "next"])
    }

    func testNumberShortcutTakesPrecedenceOverSearch() async {
        let monitor = KeyboardMonitor()
        var indices: [Int] = []
        var search = ""
        monitor.onNumberPressed = { indices.append($0) }
        monitor.onCharacterTyped = { search += $0 }
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(18, text: "1")))
        await drainKeyboardCallbacks()
        XCTAssertEqual(indices, [0])
        XCTAssertEqual(search, "")
    }

    func testEscapeCancelsWithoutCommittingOnCommandRelease() async {
        let monitor = KeyboardMonitor()
        var events: [String] = []
        monitor.onEscapePressed = { events.append("cancel") }
        monitor.onCmdReleased = { events.append("commit") }
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(53))
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(events, ["cancel"])
        XCTAssertFalse(monitor.isShowingSwitcher)
    }

    func testShortcutsPassThroughWhenSwitcherIsHidden() async {
        let monitor = KeyboardMonitor()
        var typed = false
        monitor.onCharacterTyped = { _ in typed = true }
        let letter = keyEvent(0, text: "a")
        let number = keyEvent(18, text: "1")
        withExtendedLifetime((letter, number)) {
            XCTAssertNotNil(monitor.handleEvent(type: .keyDown, event: letter))
            XCTAssertNotNil(monitor.handleEvent(type: .keyDown, event: number))
        }
        await drainKeyboardCallbacks()
        XCTAssertFalse(typed)
    }

    func testReleaseThenImmediateTabStartsANewSession() async {
        let monitor = KeyboardMonitor()
        var events: [String] = []
        monitor.onCmdTabPressed = { events.append("open") }
        monitor.onTabPressed = { events.append("next") }
        monitor.onCmdReleased = { events.append("commit") }
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        XCTAssertEqual(events, ["open", "commit", "open"])
    }

    func testPersistentSearchShortcutUsesTheActiveKeyboardLayout() async {
        let monitor = KeyboardMonitor()
        monitor.isShowingSwitcher = true
        var pins = 0
        var typed = ""
        monitor.onPersistentSearchRequested = { pins += 1 }
        monitor.onCharacterTyped = { typed += $0 }
        // On Dvorak, physical F produces U, and physical Y produces F.
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(3, text: "u"))
        await drainKeyboardCallbacks()
        XCTAssertEqual(pins, 0)
        XCTAssertEqual(typed, "u")
        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(16, text: "f"))
        await drainKeyboardCallbacks()
        XCTAssertEqual(pins, 1)
        XCTAssertEqual(typed, "u")
    }

    func testCommandDownPrewarmsOncePerPressAndNotWhileShowing() async {
        let monitor = KeyboardMonitor()
        var presses = 0
        monitor.onCommandPressed = { presses += 1 }
        let commandDown = keyEvent(55)
        let passed = monitor.handleEvent(type: .flagsChanged, event: commandDown)?.takeUnretainedValue()
        XCTAssertIdentical(passed, commandDown, "Command itself must still reach other apps")
        // Adding Shift while Command is held is not a new press.
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(56, flags: [.maskCommand, .maskShift]))
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(presses, 1)
        monitor.isShowingSwitcher = true // e.g. persistent search after Command was released
        _ = monitor.handleEvent(type: .flagsChanged, event: keyEvent(55))
        await drainKeyboardCallbacks()
        XCTAssertEqual(presses, 1)
    }
}

func keyEvent(_ code: CGKeyCode, flags: CGEventFlags = .maskCommand, text: String = "") -> CGEvent {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
    event.flags = flags
    if !text.isEmpty {
        let units = Array(text.utf16)
        units.withUnsafeBufferPointer {
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress!)
        }
    }
    return event
}

@MainActor
func drainKeyboardCallbacks() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}
