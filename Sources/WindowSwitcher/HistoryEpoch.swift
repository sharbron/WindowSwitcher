import Foundation

/// When this boot began. CGWindowIDs are reissued from scratch by each window server
/// session, so a recency list saved before a restart names unrelated windows after it.
enum HistoryEpoch {
    static let defaultsKey = "windowActivationOrderBootTime"

    /// Seconds since 1970 at which the kernel booted, or nil if it can't be read.
    static func currentBootTime() -> TimeInterval? {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &bootTime, &size, nil, 0) == 0, bootTime.tv_sec > 0 else { return nil }
        return TimeInterval(bootTime.tv_sec) + TimeInterval(bootTime.tv_usec) / 1_000_000
    }

    /// Whether history stamped `saved` belongs to the boot `current`. Unknown is never trusted.
    static func isCurrent(saved: TimeInterval?, current: TimeInterval?) -> Bool {
        guard let saved, let current else { return false }
        return abs(saved - current) < 1
    }
}
