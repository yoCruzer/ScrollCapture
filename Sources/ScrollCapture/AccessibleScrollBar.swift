import ApplicationServices
import AppKit
import CoreMedia

/// A vertical scrollbar obtained from the accessibility element under the verified
/// pointer. Never search the whole application for a convenient scrollbar.
// Lookup runs on one worker and hands off this immutable AX reference to the
// main actor. Only that actor performs an action on the returned reference.
struct AccessibleScrollBar: @unchecked Sendable {
    let element: AXUIElement
    let value: Double
    let viewport: CGRect?
    let maximum: Double?
    private let app: AXUIElement
    private let originalHit: AXUIElement
    private let scrollArea: AXUIElement

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func related(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let reference = value as! AXUIElement
        AXUIElementSetMessagingTimeout(reference, 0.12)
        return reference
    }

    private static func windowBounds(_ window: AXUIElement) -> CGRect? {
        guard let position = attribute(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    static func supportsRange(minimum: Double?, maximum: Double?, value: Double, safari: Bool) -> Bool {
        guard minimum == 0, value.isFinite, (0...1).contains(value) else { return false }
        // Safari exposes a normalized position, but both range attributes read
        // as zero. A positive current position distinguishes it from an empty bar.
        return maximum == 1 || (safari && maximum == 0 && value > 0)
    }

    // Safari reports a zero range even for a scrollable document at the top.
    // Allow a single bounded AX probe. Only new verified pixels permit another
    // dispatch and this exception never supplies evidence of a document end.
    static func canProbe(minimum: Double?, maximum: Double?, value: Double, safari: Bool) -> Bool {
        supportsRange(minimum: minimum, maximum: maximum, value: value, safari: safari)
            || (safari && minimum == 0 && maximum == 0 && value == 0)
    }

    static func resolve(_ point: CGPoint, pid: pid_t, bounds: CGRect) async -> Self? {
        await Task.detached(priority: .userInitiated) { underPointer(point, pid: pid, bounds: bounds) }.value
    }

    private static func underPointer(_ point: CGPoint, pid: pid_t, bounds: CGRect) -> Self? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        var node: AXUIElement? = hit
        for _ in 0..<18 {
            guard let current = node, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(current, 0.12)
            var owner: pid_t = 0
            guard AXUIElementGetPid(current, &owner) == .success, owner == pid else { return nil }
            if attribute(current, kAXRoleAttribute) as? String == kAXScrollAreaRole {
                guard let window = related(current, kAXWindowAttribute), windowBounds(window) == bounds,
                      let bar = related(current, kAXVerticalScrollBarAttribute),
                      attribute(bar, kAXRoleAttribute) as? String == kAXScrollBarRole,
                      let value = (attribute(bar, kAXValueAttribute) as? NSNumber)?.doubleValue,
                      canProbe(minimum: (attribute(bar, kAXMinValueAttribute) as? NSNumber)?.doubleValue,
                                    maximum: (attribute(bar, kAXMaxValueAttribute) as? NSNumber)?.doubleValue,
                                    value: value, safari: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.Safari") else { return nil }
                var windowPID: pid_t = 0, barPID: pid_t = 0
                guard AXUIElementGetPid(window, &windowPID) == .success, windowPID == pid,
                      AXUIElementGetPid(bar, &barPID) == .success, barPID == pid,
                      let barWindow = related(bar, kAXWindowAttribute), CFEqual(window, barWindow) else { return nil }
                var writable = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &writable) == .success,
                      writable.boolValue else { return nil }
                AXUIElementSetMessagingTimeout(bar, 0.12)
                return Self(element: bar, value: value, viewport: windowBounds(current),
                            maximum: (attribute(bar, kAXMaxValueAttribute) as? NSNumber)?.doubleValue, app: app, originalHit: hit, scrollArea: current)
            }
            node = related(current, kAXParentAttribute)
        }
        return nil
    }

    func stillUnderPointer(_ point: CGPoint) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, CFEqual(hit, originalHit),
                  let current = Self.related(scrollArea, kAXVerticalScrollBarAttribute) else { return false }
            return CFEqual(current, element)
        }.value
    }

    func advance(to next: Double, stillSafe: () -> Bool) -> Double? {
        guard next > value, next <= 1,
              (Self.attribute(element, kAXValueAttribute) as? NSNumber)?.doubleValue == value,
              stillSafe() else { return nil }
        // AXSet is synchronous: the target can draw and SCK can timestamp the
        // resulting frame before the call returns. Record the call boundary.
        let dispatched = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, NSNumber(value: next)) == .success else { return nil }
        return dispatched
    }
}
