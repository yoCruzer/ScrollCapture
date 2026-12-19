import XCTest
import AppKit
import CaptureCore
@testable import ScrollCapture

@MainActor
final class TextWorkflowTests: XCTestCase {
    private func wait(_ model: AppModel) async throws {
        for _ in 0..<200 where model.readingNow { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.readingNow)
    }
    private func image() throws -> Raster {
        try Raster(width:80, height:100, bytes:[UInt8](repeating:255, count:32000))
    }
    private static let reader: LocalText.Recognize = { _,_ in
        [TextLine("A", CGRect(x:1,y:1,width:30,height:15))]
    }
    func testRevokingPermissionInvalidatesPendingCopyEvenIfReenabled() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = AppModel(board:board)
        let previous = UserDefaults.standard.object(forKey:"copyTextOnFinish")
        defer {
            XCTAssertEqual(UserDefaults.standard.object(forKey:"copyTextOnFinish") as? Bool, previous as? Bool)
        }
        model.copyOnFinish = true
        model.bitmap = try image()
        board.setString("seed", forType:.string)
        model.extractText(copyIfUnchanged:board.changeCount, recognize:Self.reader)
        model.copyOnFinish = false
        model.copyOnFinish = true
        try await wait(model)
        XCTAssertEqual(model.reading?.text,"A")
        XCTAssertEqual(board.string(forType:.string),"seed")
    }
    func testClipboardOwnershipAndCropInvalidation() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = AppModel(board:board)
        model.bitmap = try image()
        model.extractText(copyIfUnchanged:board.changeCount,recognize:Self.reader)
        board.clearContents(); board.setString("new",forType:.string)
        try await wait(model)
        XCTAssertEqual(board.string(forType:.string),"new")
        model.copyText()
        XCTAssertEqual(board.string(forType:.string),"A")
        model.trimTop = 5
        await model.trimResult()
        XCTAssertNil(model.reading)
        XCTAssertFalse(model.showText)
    }
    func testPartialCancelledAndPreviewNeverOverwriteClipboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = AppModel(board:board)
        model.bitmap = try image()
        board.setString("seed",forType:.string)
        let start = board.changeCount
        model.extractText(recognize:Self.reader)
        try await wait(model)
        XCTAssertEqual(model.reading?.text,"A")
        model.unresolved = true
        model.extractText(copyIfUnchanged:start, recognize:Self.reader)
        try await wait(model)
        model.unresolved = false
        model.extractText(copyIfUnchanged:start, recognize:Self.reader)
        model.cancelReading()
        try await wait(model)
        XCTAssertEqual(model.reading?.text,"A")
        XCTAssertEqual(board.changeCount,start)
        model.extractText(copyIfUnchanged:start, recognize:Self.reader)
        try await wait(model)
        XCTAssertEqual(board.string(forType:.string),"A")
    }
}
