import SwiftUI
import AppKit

// Use the same device-only policy for a selected passage and the full result.
final class PassageView: NSTextView {
    var copyBoard: NSPasteboard?
    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return }
        let text = (string as NSString).substring(with: range)
        guard let board = copyBoard else { return }
        board.prepareForNewContents(with: [.currentHostOnly])
        board.setString(text, forType: .string)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle:"复制所选文字到本机", action:#selector(copy(_:)), keyEquivalent:"c").target = self
        menu.addItem(withTitle:"全选", action:#selector(selectAll(_:)), keyEquivalent:"a").target = self
        return menu
    }
    override func dragSelection(with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool) -> Bool { false }
}

struct TextPreview: NSViewRepresentable {
    let text: String
    let board: NSPasteboard
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let view = PassageView(frame: scroll.bounds)
        view.copyBoard = board
        view.isEditable = false; view.isSelectable = true; view.isRichText = false
        view.isAutomaticLinkDetectionEnabled = false; view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false; view.isAutomaticTextCompletionEnabled = false
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = .init(width: 16, height: 14)
        view.font = .systemFont(ofSize:16)
        view.setAccessibilityLabel("识别正文")
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let view = scroll.documentView as? NSTextView, view.string != text {
            view.string = text; view.scrollToBeginningOfDocument(nil)
        }
    }
}
