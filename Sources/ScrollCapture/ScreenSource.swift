import AppKit
// SDK 15 predates Sendable annotations. All window/filter access stays on MainActor.
@preconcurrency import ScreenCaptureKit
import CaptureCore

@MainActor
enum ScreenSource {
    // A 5K window needs 14.75 MP; continuous processing is bounded by the selected ROI.
    static func windowFits(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 16_384 && height <= 16_384 && width * height <= 16_777_216
    }

    static func windows() async throws -> [SCWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        return content.windows.filter { $0.windowLayer == 0 && $0.frame.width >= 100 && $0.frame.height >= 100 }
            .sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }
    }
    // Core Graphics reports the same global, top-left window bounds as SCWindow.
    // Fetch only the selected window while recording; discovery belongs to the picker.
    static func matches(_ entry: [String: Any], id: UInt32, pid: pid_t, bounds: CGRect) -> Bool {
        guard entry[kCGWindowNumber as String] as? UInt32 == id,
              entry[kCGWindowOwnerPID as String] as? pid_t == pid,
              entry[kCGWindowIsOnscreen as String] as? Bool == true,
              let value = entry[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: value) == bounds else { return false }
        return true
    }

    static func isCurrent(_ window: SCWindow) -> Bool {
        guard let pid = window.owningApplication?.processID,
              let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.windowID) as? [[String:Any]],
              let entry = list.first else { return false }
        return matches(entry, id: window.windowID, pid: pid, bounds: window.frame)
    }

    // Accessibility window references expose bounds and PID but no public
    // WindowServer ID. Reject indistinguishable same-process window geometry.
    static func hasUniqueBounds(_ window: SCWindow) -> Bool {
        guard let pid = window.owningApplication?.processID,
              let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let candidates = entries.filter { entry in
            guard let id = entry[kCGWindowNumber as String] as? UInt32 else { return false }
            return matches(entry, id: id, pid: pid, bounds: window.frame)
        }
        return candidates.count == 1 && candidates[0][kCGWindowNumber as String] as? UInt32 == window.windowID
    }

    static func configuration(_ filter: SCContentFilter) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = Int((filter.contentRect.width * CGFloat(filter.pointPixelScale)).rounded())
        c.height = Int((filter.contentRect.height * CGFloat(filter.pointPixelScale)).rounded())
        c.showsCursor = false; c.ignoreShadowsSingleWindow = true
        c.captureResolution = .best
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.colorSpaceName = CGColorSpace.sRGB
        c.minimumFrameInterval = CMTime(value: 1, timescale: 5)
        c.queueDepth = 3
        return c
    }
    static func screenshot(_ window: SCWindow) async throws -> Raster {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = configuration(filter)
        guard windowFits(width: config.width, height: config.height) else { throw CaptureError.windowTooLarge }
        return try await Raster(image: SCScreenshotManager.captureImage(contentFilter: filter, configuration: config))
    }
}
