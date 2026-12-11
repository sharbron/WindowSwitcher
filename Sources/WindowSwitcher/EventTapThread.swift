import Foundation

/// A long-lived thread whose run loop services the keyboard event tap.
///
/// The tap sits at the head of the session's event stream, so every keystroke on the Mac waits
/// for its callback. On the main run loop, that callback queued behind window enumeration and
/// accessibility calls, which stalled all typing system-wide and let macOS disable the tap for
/// overrunning its budget. On this thread the callback only reads locked state and hands work
/// to the main queue, so it returns in microseconds no matter what the main thread is doing.
final class EventTapThread: Thread {
    static let shared: EventTapThread = {
        let thread = EventTapThread()
        thread.name = "com.windowswitcher.event-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        thread.ready.wait()
        return thread
    }()

    private let ready = DispatchSemaphore(value: 0)
    // Written once on this thread before `ready` is signalled, read only after that.
    private var loop: CFRunLoop?

    /// The thread's run loop. Sources may be added from any thread.
    var runLoop: CFRunLoop {
        guard let loop else { preconditionFailure("EventTapThread used before it started") }
        return loop
    }

    override func main() {
        loop = CFRunLoopGetCurrent()
        // A run loop with no sources returns immediately; this port keeps it alive while no tap
        // is attached (before permission is granted, or between a stop and a restart).
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while !isCancelled {
            _ = RunLoop.current.run(mode: .default, before: .distantFuture)
        }
    }

    /// Runs `work` on this thread and waits for it, so nothing else on the thread is mid-flight
    /// when it returns. Runs inline when already on this thread.
    func performAndWait(_ work: @escaping () -> Void) {
        if Thread.current === self {
            work()
            return
        }
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            work()
            done.signal()
        }
        CFRunLoopWakeUp(runLoop)
        done.wait()
    }
}
