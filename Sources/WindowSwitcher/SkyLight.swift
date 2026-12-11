import Cocoa
import ApplicationServices
import os.log

/// Private window-server (SkyLight) and HIServices calls, the same ones AltTab relies on.
///
/// Public APIs cannot tell a window on another Space from one an app has ordered out but kept,
/// and cannot reach or raise a window on another Space. Every symbol is looked up at runtime
/// with `dlsym`, never linked: if a macOS update removes or renames one, the feature it backs
/// switches off instead of the app failing to launch. Callers must handle `nil` and `false`.
enum SkyLight {
    private static let logger = Logger(subsystem: "com.windowswitcher", category: "SkyLight")

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias ManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias WindowsInSpacesFn = @convention(c) (
        Int32, Int32, CFArray, Int32, UnsafeMutablePointer<Int64>, UnsafeMutablePointer<Int64>
    ) -> Unmanaged<CFArray>?
    private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias ProcessForPIDFn = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFrontProcessFn = @convention(c) (
        UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32
    ) -> CGError
    private typealias PostEventRecordFn = @convention(c) (
        UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>
    ) -> CGError

    /// Space types in `CGSCopyManagedDisplaySpaces`: 0 is a desktop, 4 a full-screen app.
    private static let switchableSpaceTypes: Set<Int> = [0, 4]
    /// `CGSCopyWindowsWithOptionsAndTags` option: only windows ordered in on those Spaces, so
    /// minimized windows and windows an app has hidden but kept are excluded.
    private static let orderedInWindowsOption: Int32 = 2
    /// `kCPSUserGenerated`: the activation is treated as the user's, like a Dock click.
    private static let userGeneratedActivation: UInt32 = 0x200

    private struct Functions {
        let mainConnection: MainConnectionFn?
        let managedDisplaySpaces: ManagedDisplaySpacesFn?
        let windowsInSpaces: WindowsInSpacesFn?
        let getWindow: GetWindowFn?
        let processForPID: ProcessForPIDFn?
        let setFrontProcess: SetFrontProcessFn?
        let postEventRecord: PostEventRecordFn?
    }

    private static let functions: Functions = {
        // SkyLight is loaded by AppKit already; opening it again only takes a reference.
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        func load<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
                logger.warning("Private symbol unavailable: \(name, privacy: .public)")
                return nil
            }
            return unsafeBitCast(pointer, to: type)
        }
        return Functions(
            mainConnection: load("CGSMainConnectionID", as: MainConnectionFn.self),
            managedDisplaySpaces: load("CGSCopyManagedDisplaySpaces", as: ManagedDisplaySpacesFn.self),
            windowsInSpaces: load("CGSCopyWindowsWithOptionsAndTags", as: WindowsInSpacesFn.self),
            getWindow: load("_AXUIElementGetWindow", as: GetWindowFn.self),
            processForPID: load("GetProcessForPID", as: ProcessForPIDFn.self),
            setFrontProcess: load("_SLPSSetFrontProcessWithOptions", as: SetFrontProcessFn.self),
            postEventRecord: load("SLPSPostEventRecordTo", as: PostEventRecordFn.self)
        )
    }()

    // MARK: - Spaces

    /// Desktop and full-screen Spaces that no display is currently showing, or nil if unknown.
    static func hiddenSpaceIDs() -> [Int]? {
        guard let mainConnection = functions.mainConnection,
              let copySpaces = functions.managedDisplaySpaces,
              let displays = copySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] else {
            return nil
        }
        return hiddenSpaceIDs(inDisplays: displays)
    }

    /// Parses `CGSCopyManagedDisplaySpaces` output. Separated so it can be tested with fixtures.
    static func hiddenSpaceIDs(inDisplays displays: [[String: Any]]) -> [Int] {
        displays.flatMap { display -> [Int] in
            let current = (display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
            let spaces = display["Spaces"] as? [[String: Any]] ?? []
            return spaces.compactMap { space in
                guard let id = space["ManagedSpaceID"] as? Int, id != current,
                      let type = space["type"] as? Int, switchableSpaceTypes.contains(type) else { return nil }
                return id
            }
        }
    }

    /// IDs of windows ordered in on the given Spaces, or nil if the query is unavailable.
    static func orderedInWindowIDs(onSpaces spaceIDs: [Int]) -> Set<CGWindowID>? {
        guard !spaceIDs.isEmpty else { return [] }
        guard let mainConnection = functions.mainConnection,
              let copyWindows = functions.windowsInSpaces else { return nil }
        var setTags: Int64 = 0
        var clearTags: Int64 = 0
        let spaces = spaceIDs.map { NSNumber(value: $0) } as CFArray
        guard let ids = copyWindows(mainConnection(), 0, spaces, orderedInWindowsOption, &setTags, &clearTags)?
            .takeRetainedValue() as? [NSNumber] else { return nil }
        return Set(ids.map { CGWindowID($0.uint32Value) })
    }

    // MARK: - Exact window identity

    /// The CG window ID behind an accessibility window, or nil if it can't be read.
    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let getWindow = functions.getWindow else { return nil }
        var id: CGWindowID = 0
        guard getWindow(element, &id) == .success, id != 0 else { return nil }
        return id
    }

    // MARK: - Focusing by window ID

    /// Whether `focusWindow` can work on this system.
    static var canFocusWindows: Bool {
        functions.processForPID != nil && functions.setFrontProcess != nil && functions.postEventRecord != nil
    }

    /// Makes the window the key window of its app and brings it forward, switching Space if
    /// needed. Needs no accessibility element, so it works for windows on other Spaces.
    @discardableResult
    static func focusWindow(_ windowID: CGWindowID, ownerPID: pid_t) -> Bool {
        guard let processForPID = functions.processForPID,
              let setFrontProcess = functions.setFrontProcess,
              let postEventRecord = functions.postEventRecord else { return false }
        var psn = ProcessSerialNumber()
        guard processForPID(ownerPID, &psn) == noErr else { return false }
        guard setFrontProcess(&psn, windowID, userGeneratedActivation) == .success else { return false }

        // Two synthetic window-server event records (press, then release) that make this
        // window key within its app. The layout is the one AltTab and Hammerspoon use.
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: windowID.littleEndian) { idBytes in
            for (offset, byte) in idBytes.enumerated() { bytes[0x3c + offset] = byte }
        }
        for offset in 0x20..<0x30 { bytes[offset] = 0xff }
        var posted = true
        for phase: UInt8 in [0x01, 0x02] {
            bytes[0x08] = phase
            posted = bytes.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return false }
                return postEventRecord(&psn, base) == .success
            } && posted
        }
        return posted
    }
}
