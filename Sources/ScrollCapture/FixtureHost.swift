import AppKit
import CaptureCore

/// Only synthetic content. Expected raster is generated independently of registration/cropping.
@MainActor
final class FixtureHost {
    static let shared = FixtureHost()
    var window: NSWindow?
    var scroll: FixtureScrollView?
    private(set) var reference: CGImage?
    func show() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 520, height: 440),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "ScrollCapture 合成验收窗口"
        let scroll = FixtureScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 440))
        scroll.hasVerticalScroller = false; scroll.drawsBackground = true
        let document = FixtureView(frame: NSRect(x: 0, y: 0, width: 520, height: 4400))
        // Rasterize the typography once at the target backing scale. Live and
        // offscreen font rasterizers can otherwise legitimately draw different ink.
        scroll.documentView = document
        window.contentView = scroll
        guard let rep = document.bitmapImageRepForCachingDisplay(in: document.bounds) else { return }
        document.cacheDisplay(in: document.bounds, to: rep)
        guard let image = rep.cgImage else { return }
        reference = image
        document.reference = NSImage(cgImage: image, size: document.bounds.size)
        document.needsDisplay = true
        self.window = window; self.scroll = scroll
        window.makeKeyAndOrderFront(nil)
    }
}

final class FixtureScrollView: NSScrollView {
    private(set) var taggedScrollEvents = 0
    override func scrollWheel(with event: NSEvent) {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == ScrollDriver.eventTag {
            taggedScrollEvents += 1
        }
        super.scrollWheel(with: event)
    }
}

final class FixtureView: NSView {
    var reference: NSImage?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        if let reference {
            reference.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true,
                           hints: [.interpolation: NSImageInterpolation.none])
            return
        }
        NSColor.white.setFill(); dirtyRect.fill()
        for row in max(0, Int(dirtyRect.minY / 20))..<min(220, Int(dirtyRect.maxY / 20) + 1) {
            let rect = NSRect(x: 0, y: row * 20, width: 520, height: 20)
            NSColor(calibratedRed: CGFloat((row * 37) % 193) / 255,
                    green: CGFloat((row * 71 + 41) % 191) / 255,
                    blue: CGFloat((row * 23 + 97) % 197) / 255, alpha: 1).setFill()
            rect.fill()
            let text = "行 \(String(format: "%03d", row))  ·  ScrollCapture 合成正文  ·  \(row % 7 == 0 ? "合法重复内容" : "独立行标识")"
            (text as NSString).draw(at: NSPoint(x: 12, y: row * 20 + 2), withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)])
        }
    }
}
