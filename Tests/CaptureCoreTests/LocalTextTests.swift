import XCTest
import AppKit
@testable import CaptureCore

final class LocalTextTests: XCTestCase, @unchecked Sendable {
    func testOneVisualRowOrdersMixedLanguageRunsByX() {
        let r = LocalText.assemble([.init(rows:0..<80, input:0..<80, lines:[
            .init("ROOM",.init(x:100,y:9,width:75,height:20)),
            .init("记录",.init(x:10,y:11,width:45,height:20)),
            .init("记录",.init(x:10,y:45,width:45,height:20))])])
        XCTAssertEqual(r.text,"记录 ROOM\n记录")
    }
    func testSplitAndUnsplitSeamRequiresSameWordsAndLocation() {
        let full = TextLine("城市 ROOM", .init(x:10,y:105,width:130,height:20))
        func joined(_ value:String, x:Int = 70) -> Reading {
            LocalText.assemble([.init(rows:0..<100,input:0..<180,lines:[full]),
                                .init(rows:100..<220,input:20..<220,lines:[
                                    .init("城市", .init(x:10,y:105,width:50,height:20)),
                                    .init(value, .init(x:x,y:106,width:70,height:20))])])
        }
        XCTAssertEqual(joined("ROOM").text,"城市 ROOM")
        XCTAssertTrue(joined("ROOM").canDeliver)
        XCTAssertTrue(joined("RO0M").review)
        XCTAssertTrue(joined("ROOM",x:110).review)
        XCTAssertTrue(joined("RO0M").text.contains("ROOM"))
        XCTAssertTrue(joined("RO0M").text.contains("RO0M"))
    }
    func testOneNeighborCannotConsumeTwoRepeatedObservations() {
        func line(_ y:Int) -> TextLine { .init("X",.init(x:10,y:y,width:90,height:20)) }
        let r = LocalText.assemble([.init(rows:0..<100,input:0..<180,lines:[line(110),line(122)]),
                                    .init(rows:100..<220,input:20..<220,lines:[line(116)])])
        XCTAssertTrue(r.review)
        XCTAssertFalse(r.canDeliver)
        XCTAssertEqual(r.text,"X\nX\nX")
    }
    func testDisjointRepeatsAndDrift() {
        func line(_ s: String, _ y: Int) -> TextLine { .init(s, CGRect(x: 10,y:y,width:80,height:20)) }
        func merge(_ a: [TextLine], _ b: [TextLine]) -> Reading {
            LocalText.assemble([.init(rows: 0..<100, input: 0..<180, lines:a),
                                .init(rows:100..<220,input:20..<220,lines:b)])
        }
        let shared = line("same",90)
        let r = merge([line("same",2),shared],[shared,line("same",190)])
        XCTAssertTrue(r.canDeliver)
        XCTAssertEqual(r.text, "same\nsame\nsame")
        let drift = merge([line("X",91)],[line("X",89)])
        XCTAssertTrue(drift.review)
        XCTAssertEqual(drift.text,"X")
        XCTAssertTrue(merge([line("X",89)],[line("Y",91)]).review)
        XCTAssertTrue(merge([shared],[]).review)
    }
    func testEdgeCandidateAndEmptyTextMustNotDisappear() async throws {
        let a = TextLine("A",.init(x:0,y:20,width:60,height:20))
        let b = TextLine("B",.init(x:0,y:155,width:60,height:23))
        for present in [false,true] {
            let reading = LocalText.assemble([.init(rows:0..<100,input:0..<180,lines:[a,b]),
                                              .init(rows:100..<230,input:20..<230,lines:present ? [b] : [])])
            XCTAssertEqual(reading.text,"A\nB")
            XCTAssertEqual(reading.review,!present)
        }
        for ink in [true,false] {
            var pixels = [UInt8](repeating:255,count:1024)
            if ink { pixels[512] = 0 }
            let img = try Raster(width:16,height:16,bytes:pixels)
            let reading = try await LocalText.extract(width:16,range:0..<16,read:{ _ in img },recognize:{ _,_ in [] })
            XCTAssertEqual(reading.failed.isEmpty,!ink)
            XCTAssertFalse(reading.canDeliver)
        }
    }
    func testRetryReadsOnlyFailedTileAndRespectsCrop() async throws {
        let img = try Raster(width:80,height:4000,bytes:[UInt8](repeating:255,count:80*4000*4))
        let read: LocalText.Read = { try img.crop(y:$0.lowerBound,height:$0.count) }
        let first = try await LocalText.extract(width:80,range:50..<3900,read:read,recognize:{ _, y in
            if y > 50 { throw CaptureError.storage }
            return [.init("A",.init(x:0,y:y+10,width:60,height:24))]
        })
        XCTAssertFalse(first.canDeliver)
        XCTAssertEqual(first.failed,[2050..<3900])
        let next = try await LocalText.extract(width:80,range:50..<3900,read:{ rows in
            XCTAssertEqual(rows,2050..<3900)
            return try await read(rows)
        }, retry:first,recognize:{ _,y in [.init("A",.init(x:0,y:y+10,width:60,height:24))] })
        XCTAssertEqual(next.text,"A\nA")
        XCTAssertTrue(next.canDeliver)
    }
    func testUnlinkedPixelsAndConcurrentSessions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = try CaptureSession(root:root), b = try CaptureSession(root:root)
        let image = try Raster(width:2,height:3,bytes:Array(0..<24))
        _ = try await a.accept(image); _ = try await b.accept(image)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        await a.cancel()
        let got = try await b.read(y:0,height:3)
        XCTAssertEqual(got,image)
        do { _ = try await a.read(y:0,height:3); XCTFail() } catch {}
    }
    @MainActor func testBilingualVision() async throws {
        let image = NSImage(size:NSSize(width:720,height:200))
        image.lockFocus()
        NSColor.white.setFill(); NSRect(x:0,y:0,width:720,height:200).fill()
        for (y, title) in [(130,"FIRST 12345"),(65,"欢迎阅读"),(10,"LAST 98765")] {
            (title as NSString).draw(at: NSPoint(x:32,y:y), withAttributes:[.font:NSFont.systemFont(ofSize:36),.foregroundColor:NSColor.black])
        }
        image.unlockFocus()
        let r = try Raster(image:XCTUnwrap(image.cgImage(forProposedRect:nil,context:nil,hints:nil)))
        let result = try await LocalText.extract(width:r.width,range:0..<r.height,read:{ _ in r })
        XCTAssertTrue(result.canDeliver)
        XCTAssertEqual(result.text.filter { !$0.isWhitespace },"FIRST12345欢迎阅读LAST98765")
    }
}
