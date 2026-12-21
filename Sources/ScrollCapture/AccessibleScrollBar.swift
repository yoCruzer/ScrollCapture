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
    let page: CGRect?
    private let document: AXUIElement?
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
        let safari = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.Safari"
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        if let area = ancestorScrollArea(hit, pid: pid, deadline: deadline) {
            return make(area, hit: hit, pid: pid, bounds: bounds, safari: safari, point: point)
        }
        // Safari sometimes reports only the split group at a content point.
        // Search that group, omitting browser chrome, off-point bounds and
        // unrelated windows. Require a unique scroll area with a web document.
        guard safari, let (area, document) = safariContent(hit, point: point, deadline: deadline) else { return nil }
        return make(area, hit: hit, pid: pid, bounds: bounds, safari: true, point: point, document: document)
    }

    private static func ancestorScrollArea(_ hit: AXUIElement, pid: pid_t, deadline: Double) -> AXUIElement? {
        var node: AXUIElement? = hit
        for _ in 0..<18 {
            guard let current = node, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(current, 0.12)
            var owner: pid_t = 0
            guard AXUIElementGetPid(current, &owner) == .success, owner == pid else { return nil }
            if attribute(current, kAXRoleAttribute) as? String == kAXScrollAreaRole { return current }
            node = related(current, kAXParentAttribute)
        }
        return nil
    }

    private static func webDocument(_ area: AXUIElement, point: CGPoint) -> AXUIElement? {
        let children = attribute(area, kAXChildrenAttribute) as? [AXUIElement] ?? []
        guard children.count <= 16 else { return nil }
        let pages = children.filter { child in
            AXUIElementSetMessagingTimeout(child, 0.12)
            return attribute(child, kAXRoleAttribute) as? String == "AXWebArea" &&
                windowBounds(child)?.contains(point) == true
        }
        return pages.count == 1 ? pages[0] : nil
    }

    private static func safariContent(_ hit: AXUIElement, point: CGPoint, deadline: Double) -> (AXUIElement, AXUIElement)? {
        guard attribute(hit, kAXRoleAttribute) as? String == kAXSplitGroupRole else { return nil }
        var pending = [hit]
        var found: (AXUIElement, AXUIElement)?
        for _ in 0..<32 {
            guard let node = pending.popLast() else { return found }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(node, 0.12)
            guard windowBounds(node)?.contains(point) == true else { continue }
            switch attribute(node, kAXRoleAttribute) as? String {
            case kAXScrollAreaRole:
                if let document = webDocument(node, point: point) {
                    guard found == nil else { return nil }
                    found = (node, document)
                }
            case kAXSplitGroupRole, kAXTabGroupRole, kAXGroupRole:
                let children = attribute(node,kAXChildrenAttribute) as? [AXUIElement] ?? []
                guard children.count + pending.count <= 32 else { return nil }
                pending.append(contentsOf: children)
            default: break
            }
        }
        return nil
    }

    private static func make(_ area: AXUIElement, hit: AXUIElement, pid: pid_t, bounds: CGRect,
                             safari: Bool, point: CGPoint, document: AXUIElement? = nil) -> Self? {
        guard let window = related(area,kAXWindowAttribute), windowBounds(window) == bounds,
              let bar = related(area,kAXVerticalScrollBarAttribute),
              attribute(bar,kAXRoleAttribute) as? String == kAXScrollBarRole,
              let value = (attribute(bar,kAXValueAttribute) as? NSNumber)?.doubleValue else { return nil }
        let maximum = (attribute(bar,kAXMaxValueAttribute) as? NSNumber)?.doubleValue
        guard canProbe(minimum:(attribute(bar,kAXMinValueAttribute) as? NSNumber)?.doubleValue,
                       maximum:maximum, value:value, safari:safari) else { return nil }
        var windowPID: pid_t = 0, barPID: pid_t = 0, areaPID: pid_t = 0
        guard AXUIElementGetPid(window,&windowPID) == .success, windowPID == pid,
              AXUIElementGetPid(area,&areaPID) == .success, areaPID == pid,
              AXUIElementGetPid(bar,&barPID) == .success, barPID == pid,
              let barWindow = related(bar,kAXWindowAttribute), CFEqual(window,barWindow) else { return nil }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(bar,kAXValueAttribute as CFString,&writable) == .success,
              writable.boolValue else { return nil }
        let doc = safari ? (document ?? webDocument(area,point:point)) : nil
        if let doc {
            var documentPID: pid_t = 0
            guard AXUIElementGetPid(doc,&documentPID) == .success, documentPID == pid,
                  let documentWindow = related(doc,kAXWindowAttribute), CFEqual(window,documentWindow) else { return nil }
        }
        return Self(element:bar,value:value,viewport:windowBounds(area),maximum:maximum,
                    page:doc.flatMap(windowBounds),document:doc,originalHit:hit,scrollArea:area)
    }

    var browserPosition: BrowserScrollPosition? {
        guard maximum == 0, let viewport, let page else { return nil }
        return BrowserScrollPosition(viewport:viewport,page:page,value:value)
    }

    func hasSameTarget(as other: Self) -> Bool {
        guard CFEqual(element,other.element), CFEqual(scrollArea,other.scrollArea) else { return false }
        switch (document,other.document) {
        case (nil,nil): return true
        case let (a?,b?): return CFEqual(a,b)
        default: return false
        }
    }

    func stillUnderPointer(_ point: CGPoint, pid: pid_t, bounds: CGRect) async -> Bool {
        guard let current = await Self.resolve(point,pid:pid,bounds:bounds) else { return false }
        return CFEqual(originalHit,current.originalHit) && hasSameTarget(as:current)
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
