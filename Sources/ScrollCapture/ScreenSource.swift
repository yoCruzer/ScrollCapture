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

    static func unobscured(_ window: SCWindow, region: CGRect, scale: CGFloat) -> Bool {
        guard scale > 0, let entries = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow,.excludeDesktopElements],
                                                                  window.windowID) as? [[String:Any]] else { return false }
        let body = CGRect(x:window.frame.minX + region.minX/scale, y:window.frame.minY + region.minY/scale,
                          width:region.width/scale, height:region.height/scale)
        for entry in entries {
            if entry[kCGWindowOwnerPID as String] as? pid_t == ProcessInfo.processInfo.processIdentifier { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            guard let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:bounds) else { return false }
            guard frame.intersects(body) else { continue }
            // Dock may publish a click-through, display-sized layer on macOS.
            // Only exempt that exact system layer, never another app's overlay.
            if entry[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.dockWindow)),
               let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
               NSRunningApplication(processIdentifier:pid)?.bundleURL?.path == "/System/Library/CoreServices/Dock.app",
               NSScreen.screens.contains(where:{ screen in
                   guard let top = NSScreen.screens.first?.frame.maxY else { return false }
                   return CGRect(x:screen.frame.minX,y:top-screen.frame.maxY,
                                 width:screen.frame.width,height:screen.frame.height) == frame
               }) { continue }
            return false
        }
        return true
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
