import ApplicationServices

/// Unwraps the opaque `AXValue`s that accessibility returns for positions and sizes.
enum AXGeometry {
    /// Converts an accessibility attribute to an `AXValue`, or nil if it is some other type.
    ///
    /// The accessibility API returns position and size as an opaque `AXValue`, never as a
    /// bridged `CGPoint`/`CGSize` — casting the `AnyObject` straight to `CGPoint` always
    /// yields nil, which silently disables any matching built on it.
    private static func asAXValue(_ value: AnyObject?) -> AXValue? {
        guard let value = value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        // Cast is safe: the CFTypeID was verified to be AXValue immediately above.
        // A conditional `as?` cast is rejected by the compiler for CoreFoundation types.
        // swiftlint:disable:next force_cast
        return (value as! AXValue)
    }

    static func cgPoint(from value: AnyObject?) -> CGPoint? {
        guard let axValue = asAXValue(value) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func cgSize(from value: AnyObject?) -> CGSize? {
        guard let axValue = asAXValue(value) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }
}
