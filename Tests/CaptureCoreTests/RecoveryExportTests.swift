import XCTest
import ImageIO
@testable import CaptureCore

final class RecoveryExportTests: XCTestCase, @unchecked Sendable {
    let fixture = RegistrationTests()
    func testSparseMarkerCannotHideAlternativeFullResidualMatches() throws {
        func frame(_ origin: Int) throws -> Raster {
            var pixels: [UInt8] = []
            for y in origin..<(origin+160) {
                for x in 0..<1024 {
                    let row = x < 7 ? y : y % 80
                    let v = (row*1097+x*733+17) &* 31
                    pixels += [UInt8(truncatingIfNeeded:v),UInt8(truncatingIfNeeded:v>>8),UInt8(truncatingIfNeeded:v>>16),255]
                }
            }
            return try Raster(width:1024,height:160,bytes:pixels)
        }
        let a = try frame(0), b = try frame(20)
        // Different sampled ranking cannot turn a second fully acceptable displacement into uniqueness.
        XCTAssertThrowsError(try Registration.estimate(previous:a,next:b))
    }
    func testLongPeriodOutsideCommitSearchCannotAliasGapAsSmallStep() async throws {
        func periodic(_ start: Int) throws -> Raster {
            var bytes: [UInt8] = []
            for y in start..<(start+160) { bytes += try fixture.viewport(at:y % 150,height:1).bytes }
            return try Raster(width:64,height:160,bytes:bytes)
        }
        let s = try CaptureSession()
        _ = try await s.accept(periodic(0))
        do { _ = try await s.accept(periodic(20)); XCTFail("even a true small motion is ambiguous when another overlap aliases it") } catch {}
        do { _ = try await s.accept(periodic(170)); XCTFail("150-row alias must not hide a gap") } catch {}
        let size = await s.dimensions(); XCTAssertEqual(size.height,160)
    }
    func testLegalRepeatedBandsKeepDistinctPositions() async throws {
        func frame(_ start: Int, _ h: Int = 160) throws -> Raster {
            var bytes: [UInt8] = []
            for y in start..<(start+h) {
                // 12-row bands repeat, separated by unique evidence. Repetition is content, not duplication.
                let source = y % 80 < 12 ? y % 12 : y
                bytes += try fixture.viewport(at:source,height:1).bytes
            }
            return try Raster(width:64,height:h,bytes:bytes)
        }
        let s = try CaptureSession()
        for pos in stride(from:0,through:400,by:40) { _ = try await s.accept(frame(pos)) }
        let result = try await s.read(y:0,height:560)
        XCTAssertEqual(result,try frame(0,560))
    }
    func testFractionalInterpolationRejectsRatherThanAccumulateDrift() throws {
        let a = try fixture.viewport(at:0), b = try fixture.viewport(at:30), c = try fixture.viewport(at:31)
        let blended = zip(b.bytes,c.bytes).map { UInt8((UInt16($0)+UInt16($1))/2) }
        XCTAssertThrowsError(try Registration.estimate(previous:a,next:Raster(width:64,height:160,bytes:blended)))
    }
    func testDuplicateTexturedFrameAddsNothing() async throws {
        let s = try CaptureSession(), image = try fixture.viewport(at:0)
        _ = try await s.accept(image)
        let coverage = try await s.accept(image)
        XCTAssertEqual(coverage.appended,0); XCTAssertEqual(coverage.seams,0)
    }
    func testCancelledPermitCannotCommitOldFrame() async throws {
        let s = try CaptureSession(), permit = CommitPermit()
        _ = try await s.accept(fixture.viewport(at:0))
        permit.invalidate()
        do { _ = try await s.accept(fixture.viewport(at:50),permit:permit); XCTFail() } catch is CancellationError {} catch { XCTFail("wrong error") }
        let size = await s.dimensions(); XCTAssertEqual(size.height,160)
        let coverage = try await s.accept(fixture.viewport(at:50)); XCTAssertEqual(coverage.height,210)
        await s.seal()
        do { _ = try await s.accept(fixture.viewport(at:100)); XCTFail() } catch {}
    }
    func testEndManifestRequiresEvidenceAndTailInExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let s = try CaptureSession(root:root)
        _ = try await s.accept(fixture.viewport(at:0))
        await s.seal()
        for (n, partial, end, height, expected) in [
            ("end",false,true,160,true), ("manual",false,false,160,false),
            ("partial",true,true,160,false), ("crop",false,true,159,false)
        ] {
            let dir = try await s.exportParts(parent:root,name:n,partial:partial,range:0..<height,documentEnd:end)
            let data = try Data(contentsOf:dir.appendingPathComponent("manifest.json"))
            let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
            XCTAssertEqual(manifest["documentEndConfirmed"] as? Bool,expected,n)
        }
    }
    func testPartsExactOrderAndExistingDestinationPreserved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let s = try CaptureSession(root:root)
        for y in stride(from:0,through:300,by:60) { _ = try await s.accept(fixture.viewport(at:y)) }
        await s.seal()
        let output = try await s.exportParts(parent:root,name:"result",partial:true,partPixels:64*100)
        let manifest = try JSONSerialization.jsonObject(with:Data(contentsOf:output.appendingPathComponent("manifest.json"))) as! [String:Any]
        XCTAssertEqual(manifest["height"] as? Int,460)
        XCTAssertEqual(manifest["integrity"] as? String,"partial-unconfirmed-tail")
        let parts = manifest["parts"] as! [[String:Any]]
        XCTAssertEqual(parts.count,5)
        var bytes: [UInt8] = []
        for (i,part) in parts.enumerated() {
            XCTAssertEqual(part["y"] as? Int,i*100)
            let data = try Data(contentsOf:output.appendingPathComponent(part["file"] as! String))
            let source = CGImageSourceCreateWithData(data as CFData,nil)!
            bytes += try Raster(image:CGImageSourceCreateImageAtIndex(source,0,nil)!).bytes
        }
        XCTAssertEqual(bytes,try fixture.viewport(at:0,height:460).bytes)
        do { _ = try await s.exportParts(parent:root,name:"result",partial:false); XCTFail() } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:output.path).count,6)
        do { _ = try await s.exportParts(parent:root.appendingPathComponent("absent"),name:"failure",partial:false); XCTFail() } catch {}
        let retry = try await s.exportParts(parent:root,name:"retry",partial:false,partPixels:64*100)
        XCTAssertTrue(FileManager.default.fileExists(atPath:retry.appendingPathComponent("part-0005.png").path))
        let trimmed = try await s.exportParts(parent:root,name:"trimmed",partial:false,partPixels:64*100,range:17..<331)
        let trimmedManifest = try JSONSerialization.jsonObject(with:Data(contentsOf:trimmed.appendingPathComponent("manifest.json"))) as! [String:Any]
        XCTAssertEqual(trimmedManifest["sourceStartY"] as? Int,17)
        XCTAssertEqual(trimmedManifest["height"] as? Int,314)
        let trimmedParts = trimmedManifest["parts"] as! [[String:Any]]
        var trimmedBytes: [UInt8] = []
        for part in trimmedParts {
            let data = try Data(contentsOf:trimmed.appendingPathComponent(part["file"] as! String))
            let source = CGImageSourceCreateWithData(data as CFData,nil)!
            trimmedBytes += try Raster(image:CGImageSourceCreateImageAtIndex(source,0,nil)!).bytes
        }
        XCTAssertEqual(trimmedBytes,try fixture.viewport(at:17,height:314).bytes)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:root.path).contains { $0.hasPrefix(".ScrollCapture-export-") })
    }
    func testExportCancellationLeavesNoDestinationOrStage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let s = try CaptureSession(root:root)
        _ = try await s.accept(fixture.viewport(at:0)); await s.seal()
        let task = Task { try await s.exportParts(parent:root,name:"cancelled",partial:false,partPixels:64) }
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("cancelled").path))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:root.path).contains { $0.hasPrefix(".ScrollCapture-export-") })
    }
    func testExpiredFrameDoesNotAdvanceCoverage() async throws {
        let session = try CaptureSession()
        let first = try fixture.viewport(at: 0)
        let second = try fixture.viewport(at: 40)
        for frame in [first, second] {
            do {
                _ = try await session.accept(frame, checkFreshness: { throw CaptureError.staleFrame })
                XCTFail("Expired frame committed")
            } catch CaptureError.staleFrame {}
            let coverage = try await session.accept(frame)
            XCTAssertEqual(coverage.appended, frame == first ? first.height : 40)
        }
    }

    func testThinResultCrossesRasterHeightBeforePixelBudget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try CaptureSession(root: root)
        for y in stride(from: 0, through: 65_400, by: 100) {
            _ = try await session.accept(fixture.viewport(at: y))
        }
        await session.seal()
        let size = await session.dimensions()
        XCTAssertEqual(size.height, 65_560)
        let rows = Raster.outputRows(width: size.width)
        XCTAssertEqual(rows, 65_536)
        XCTAssertEqual(Raster.previewRows(width: 64, height: 65_536), 65_536)
        XCTAssertEqual(Raster.previewRows(width: 64, height: 65_537), 16_384)
        XCTAssertEqual(Raster.outputRows(width: 128), 62_500)
        let preview = try await session.read(y: 0, height: rows)
        XCTAssertEqual(preview.height, rows)
        let folder = try await session.exportParts(parent: root, name: "thin", partial: false)
        let last = try Data(contentsOf: folder.appendingPathComponent("part-0005.png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(last as CFData, nil))
        let tail = try Raster(image: XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        XCTAssertEqual(tail, try fixture.viewport(at: rows, height: size.height - rows))
        do { _ = try await session.read(y: Int.max, height: 1); XCTFail() } catch {}
    }

    func testAlphaChangeInOtherwiseMatchingOverlapIsRejected() throws {
        let a = try fixture.viewport(at: 0)
        var bytes = a.bytes
        bytes[3] = 254
        let b = try Raster(width: a.width, height: a.height, bytes: bytes)
        XCTAssertThrowsError(try Registration.validate(a, y: 0, b, y: 0, rows: a.height))
        XCTAssertNoThrow(try Registration.validate(b, y: 0, b, y: 0, rows: b.height))
        XCTAssertThrowsError(try Registration.validate(a, y: Int.max, b, y: 0, rows: 1))
    }

    func testInvalidCropExtremeCoordinatesDoNotTrap() throws {
        let r = try fixture.viewport(at:0)
        XCTAssertThrowsError(try r.crop(x:Int.max,y:0,width:Int.max,height:2))
        XCTAssertThrowsError(try r.crop(y:Int.max,height:Int.max))
    }
}
