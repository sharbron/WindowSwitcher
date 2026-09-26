import Cocoa
@preconcurrency import ScreenCaptureKit
import CoreImage

/// Uses the screenshot API on Sonoma+, with a single-frame SCStream on Ventura.
actor ScreenCaptureService {
    /// Captures are bounded to this pixel size. The largest thumbnail the UI can draw is 300pt,
    /// so 640px covers a 2x Retina display with headroom; the native bitmap would be ~20MB.
    static let maxPixelSize = CGSize(width: 640, height: 480)

    private var shareableWindows: [CGWindowID: SCWindow] = [:]
    private var lastEnumeration = Date.distantPast
    /// Concurrent captures share one enumeration instead of each starting their own.
    private var enumeration: Task<[CGWindowID: SCWindow], Error>?

    func capture(_ window: WindowInfo) async -> NSImage? {
        guard !window.isMinimized, CGPreflightScreenCaptureAccess() else { return nil }
        do {
            try Task.checkCancellation()
            // A miss can mean a newly opened window, so re-enumerate for it — but at most once per
            // pass. Windows ScreenCaptureKit never lists would otherwise each trigger a full scan.
            let age = Date().timeIntervalSince(lastEnumeration)
            if age > 2 || (shareableWindows[window.id] == nil && age > 0.5) {
                try await enumerate()
            }
            try Task.checkCancellation()
            guard let target = shareableWindows[window.id] else { return nil }
            // Size from the CG bounds taken when the switcher opened; SCWindow.frame can be up
            // to two seconds old, which distorts a window resized just before Cmd+Tab.
            let frame = window.bounds.isEmpty ? target.frame : window.bounds
            guard frame.width > 0, frame.height > 0 else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let config = SCStreamConfiguration()
            let scale = min(Self.maxPixelSize.width / frame.width, Self.maxPixelSize.height / frame.height, 1)
            config.width = max(1, Int(frame.width * scale))
            config.height = max(1, Int(frame.height * scale))
            config.showsCursor = false
            config.capturesAudio = false
            let image: CGImage
            if #available(macOS 14.0, *) {
                config.ignoreShadowsSingleWindow = true
                image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            } else {
                image = try await StreamScreenshot().capture(filter: filter, configuration: config)
            }
            try Task.checkCancellation()
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        } catch {
            return nil // Permission denial, a vanished window, or cancellation: keep the icon.
        }
    }

    /// Refreshes the shareable window list ahead of a likely Cmd+Tab, so the first capture of
    /// the pass does not also pay for enumeration. Cheap to call often: it is rate limited.
    func prewarm() async {
        guard CGPreflightScreenCaptureAccess(), Date().timeIntervalSince(lastEnumeration) > 2 else { return }
        try? await enumerate()
    }

    private func enumerate() async throws {
        if let enumeration {
            // Assign here too: actor re-entry order does not guarantee the owner resumes first.
            shareableWindows = try await enumeration.value
            return
        }
        let task = Task {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            return Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        }
        enumeration = task
        defer { enumeration = nil }
        shareableWindows = try await task.value
        lastEnumeration = Date()
    }
}

/// A bounded one-frame adapter for macOS 13. All continuation state belongs to `queue`.
private final class StreamScreenshot: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.windowswitcher.screenshot")
    private var continuation: CheckedContinuation<CGImage, Error>?
    private var stream: SCStream?
    private var cancelled = false
    /// Creating a CIContext is expensive; one shared, thread-safe instance serves every frame.
    private static let context = CIContext()

    func capture(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard !self.cancelled else { continuation.resume(throwing: CancellationError()); return }
                    self.continuation = continuation
                    let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
                    self.stream = stream
                    do {
                        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                        stream.startCapture { error in
                            self.queue.async {
                                if let error {
                                    self.finish(.failure(error))
                                } else if self.continuation == nil {
                                    // Cancellation may have arrived while startCapture was pending.
                                    stream.stopCapture { _ in }
                                }
                            }
                        }
                        self.queue.asyncAfter(deadline: .now() + 2) {
                            self.finish(.failure(CancellationError()))
                        }
                    } catch {
                        self.finish(.failure(error))
                    }
                }
            }
        } onCancel: {
            self.queue.async {
                self.cancelled = true
                self.finish(.failure(CancellationError()))
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, continuation != nil, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        let image = CIImage(cvImageBuffer: buffer)
        guard let result = Self.context.createCGImage(image, from: image.extent) else { return }
        finish(.success(result))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.finish(.failure(error)) }
    }

    private func finish(_ result: Result<CGImage, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        stream?.stopCapture { _ in }
        stream = nil
        continuation.resume(with: result)
    }
}
