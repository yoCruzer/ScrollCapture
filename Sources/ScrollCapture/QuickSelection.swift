import AppKit
import ScreenCaptureKit

// Event counts only. No key codes, characters or typed text are retained.
// The initial screenshot can arrive well after the overlay has disappeared.
struct SelectionInput: Equatable {
    let counts: [UInt32]
    let pointer: CGPoint?
    static func current() -> Self {
        // A queued drag from the completed gesture can be counted after mouse-up.
        // A new gesture changes a mouse-down count or the pointer position.
        let events: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                     .otherMouseDown, .scrollWheel]
        return Self(counts:events.map { CGEventSource.counterForEventType(.combinedSessionState, eventType:$0) },
                    pointer:CGEvent(source:nil)?.location)
    }
}

@MainActor
final class SelectionHandoff {
    private var baseline: SelectionInput?
    var pending: Bool { baseline != nil }
    func begin(_ input: SelectionInput) { baseline = input }
    func clear() { baseline = nil }
    func valid(_ input: SelectionInput) -> Bool { baseline == input && input.pointer != nil }
}

/// Draw directly over the target. No screen-wide bitmap, saved window names or
/// synthetic mouse movement. Cocoa space is converted only once, at mouse-up.
@MainActor
final class QuickSelection: NSPanel {
    override var canBecomeKey: Bool { true }
    private var reply: ((CGRect?) -> Void)?
    private(set) var input: SelectionInput?
    private var timeout: Task<Void,Never>?

    init(frame: CGRect, pixels: CGSize, willCopy: Bool, completion: @escaping (CGRect?) -> Void) {
        reply = completion
        super.init(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
        animationBehavior = .none; isReleasedWhenClosed = false
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isRestorable = false; hidesOnDeactivate = false; level = .floating
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        let canvas = SelectionCanvas(frame: CGRect(origin:.zero,size:frame.size))
        canvas.willCopy = willCopy
        canvas.complete = { [weak self] a,b in
            self?.end(Self.region(a, b, size:frame.size, pixels:pixels))
        }
        contentView = canvas
        makeKeyAndOrderFront(nil)
        makeFirstResponder(canvas)
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(45)) } catch { return }
            self?.end(nil)
        }
    }
    static func region(_ a: CGPoint, _ b: CGPoint, size: CGSize, pixels: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0, pixels.width > 0, pixels.height > 0,
              abs(a.x-b.x) >= 2, abs(a.y-b.y) >= 2 else { return nil }
        let sx = pixels.width / size.width, sy = pixels.height / size.height
        let left = floor(min(a.x,b.x)*sx), top = floor(min(a.y,b.y)*sy)
        let right = floor(max(a.x,b.x)*sx)+1, bottom = floor(max(a.y,b.y)*sy)+1
        let rect = CGRect(x:left,y:top,width:right-left,height:bottom-top)
            .intersection(CGRect(origin:.zero,size:pixels))
        return rect.width >= 32 && rect.height >= 64 ? rect : nil
    }
    override func cancelOperation(_ sender: Any?) { end(nil) }
    func end(_ selection: CGRect?) {
        timeout?.cancel()
        orderOut(nil)
        guard let selection else {
            let callback = reply; reply = nil; input = nil
            callback?(nil); return
        }
        input = .current()
        // Keep cancellation live during the WindowServer transition.
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, let callback = reply else { return }
            reply = nil
            callback(input == .current() ? selection : nil)
        }
    }
}

private final class SelectionCanvas: NSView {
    var willCopy = false
    var complete: ((CGPoint,CGPoint) -> Void)?
    var anchor: CGPoint?, cursor: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.crosshair) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.cancelOperation(nil) }
        else { super.keyDown(with:event) }
    }
    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow,from:nil); cursor = anchor; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        cursor = convert(event.locationInWindow,from:nil); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let anchor else { return }
        complete?(anchor, convert(event.locationInWindow,from:nil))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill(); bounds.fill()
        if let a = anchor, let b = cursor {
            let rect = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
            NSColor.clear.setFill(); rect.fill(using:.copy)
            NSColor.systemTeal.setStroke()
            let border = NSBezierPath(rect:rect); border.lineWidth = 2; border.stroke()
        } else {
            let message = "框选滚动正文  ·  松开后自动识别" + (willCopy ? "并复制" : "，仅预览") + "  ·  Esc 取消"
            let text = NSAttributedString(string:message,attributes:[.font:NSFont.systemFont(ofSize:14,weight:.medium),.foregroundColor:NSColor.white])
            let box = CGRect(x:(bounds.width-text.size().width)/2-14,y:24,width:text.size().width+28,height:40)
            NSColor.black.withAlphaComponent(0.82).setFill()
            NSBezierPath(roundedRect:box,xRadius:12,yRadius:12).fill()
            text.draw(at:CGPoint(x:box.minX+14,y:box.minY+11))
        }
    }
}
