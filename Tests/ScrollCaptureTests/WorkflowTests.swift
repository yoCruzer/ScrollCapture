import AppKit
import CoreImage
import XCTest
import CaptureCore
@testable import ScrollCapture

@MainActor
final class WorkflowTests: XCTestCase {
    func testSafariScrollBarWithZeroRangeRequiresPositiveNormalizedPosition() {
        XCTAssertTrue(AccessibleScrollBar.supportsRange(minimum: 0, maximum: 0, value: 0.09878479, safari: true))
        XCTAssertTrue(AccessibleScrollBar.supportsRange(minimum: 0, maximum: 1, value: 0, safari: false))
        for position in [0, -0.1, 1.01, Double.nan] {
            XCTAssertFalse(AccessibleScrollBar.supportsRange(minimum: 0, maximum: 0, value: position, safari: true))
        }
        XCTAssertFalse(AccessibleScrollBar.supportsRange(minimum: 0, maximum: 0, value: 0.1, safari: false))
        XCTAssertFalse(AccessibleScrollBar.supportsRange(minimum: nil, maximum: 0, value: 0.1, safari: true))
        XCTAssertFalse(AccessibleScrollBar.supportsRange(minimum: 0, maximum: nil, value: 0.1, safari: true))
    }

    private func sample() throws -> Raster {
        let bytes = (0..<8).flatMap { row in (0..<10).flatMap { column in
            [UInt8(row), UInt8(column), UInt8(127), UInt8(255)]
        } }
        return try Raster(width: 10, height: 8, bytes: bytes)
    }

    func testFirstScreenRepaintAndTransientGapRecoverFromConfirmedFrame() async throws {
        func frame(_ origin: Int) throws -> Raster {
            var pixels = [UInt8]()
            for y in origin..<(origin + 160) {
                for x in 0..<64 {
                    if y < 10 || (150..<160).contains(y) {
                        pixels += [255, 255, 255, 255]
                        continue
                    }
                    let value = (y * 1097 + x * 733) &* 2971
                    pixels += [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 9),
                               UInt8(truncatingIfNeeded: value >> 16), 255]
                }
            }
            return try Raster(width: 64, height: 160, bytes: pixels)
        }
        let model = AppModel(), engine = try CaptureSession()
        func observe(_ origin: Int) async throws {
            let raster = try frame(origin)
            do {
                let coverage = try await engine.accept(raster)
                model.showCoverage(coverage, frame: raster, time: 1)
            } catch { model.handleFrameFailure(error) }
        }

        try await observe(0)
        try await observe(0)
        XCTAssertFalse(model.paused)
        model.automatic = true
        try await observe(500)
        XCTAssertFalse(model.automatic)
        XCTAssertTrue(model.unresolved)
        XCTAssertFalse(model.paused, "Continue inspecting frames while the confirmed height is frozen")
        try await observe(0)
        XCTAssertTrue(model.unresolved, "Identical pixels cannot certify recovery")
        XCTAssertEqual(model.confirmedHeight, 160)
        try await observe(20)
        XCTAssertEqual(model.seams, 1)
        XCTAssertEqual(model.confirmedHeight, 180)
        XCTAssertFalse(model.unresolved)
        let tail = try await engine.read(y: 20, height: 160)
        XCTAssertEqual(tail, try frame(20))

        model.handleFrameFailure(CaptureError.geometryChanged)
        XCTAssertTrue(model.paused, "Geometry failures still require explicit intervention")
    }

    func testUnmatchedFramesCannotExtendRecoveryWindowOrReopenPause() {
        let model = AppModel()
        model.handleFrameFailure(CaptureError.ambiguous, now: 10)
        XCTAssertTrue(model.canInspectFrame(at: 11))
        model.handleFrameFailure(CaptureError.noOverlap, now: 11.9)
        XCTAssertFalse(model.canInspectFrame(at: 12))
        XCTAssertTrue(model.paused)
        XCTAssertTrue(model.unresolved)
        XCTAssertFalse(model.canInspectFrame(at: 50))
    }

    func testUnconfirmedSelectionCannotStartExport() async throws {
        let model = AppModel()
        model.bitmap = try sample(); model.selecting = true
        model.beginSave()
        XCTAssertFalse(model.exporting, "The selection preview must not silently export the entire window.")
        let previous = model.status
        await model.copy()
        XCTAssertEqual(model.status, previous)
    }

    func testChangingTargetInvalidatesVisiblePreview() throws {
        let model = AppModel()
        model.bitmap = try sample(); model.selecting = true
        model.region = CGRect(x: 1, y: 1, width: 4, height: 4)
        model.selectWindow(42)
        XCTAssertEqual(model.selected, 42)
        XCTAssertNil(model.bitmap)
        XCTAssertNil(model.region)
        XCTAssertFalse(model.selecting)
        model.busy = true
        model.selectWindow(43)
        XCTAssertEqual(model.selected, 42, "A busy operation still owns its target.")
    }

    func testAutomaticNoticeSurvivesFrameStatusAndRepeatedStops() {
        let model = AppModel()
        model.automatic = true; model.automaticNotice = "正在尝试自动滚动"
        model.stopAutomatic()
        XCTAssertFalse(model.automatic)
        XCTAssertEqual(model.automaticNotice, "自动滚动已停止。")
        model.automaticNotice = "目标失焦；已切回手动。"
        model.status = "画面已定位，尚无新增覆盖"
        model.stopAutomatic()
        XCTAssertEqual(model.automaticNotice, "目标失焦；已切回手动。")
    }

    func testConsecutiveCropsUseCurrentResultAndPreserveInvalidInput() async throws {
        let model = AppModel()
        model.bitmap = try sample()
        model.trimTop = 2; model.trimBottom = 1
        XCTAssertTrue(model.canTrimResult)
        await model.trimResult()
        XCTAssertEqual(model.resultHeight, 5)
        XCTAssertEqual(model.bitmap?.bytes.first, 2)
        model.trimTop = 1; model.trimBottom = 1
        await model.trimResult()
        XCTAssertEqual(model.resultHeight, 3)
        XCTAssertEqual(model.bitmap?.bytes.first, 3)
        let retained = model.bitmap
        model.trimTop = 2; model.trimBottom = 1
        XCTAssertFalse(model.canTrimResult)
        await model.trimResult()
        XCTAssertEqual(model.bitmap, retained, "Invalid crop must keep the last usable result.")
        model.trimTop = -1; model.trimBottom = 0
        XCTAssertFalse(model.canTrimResult)
        model.trimTop = Int.max
        XCTAssertFalse(model.canTrimResult)
    }
}

@MainActor
final class CaptureInteractionTests: XCTestCase {
    func testGapExpiresWhileDisplayIsIdleAndCancelledTimerCannotPauseNextCapture() async throws {
        let idle = AppModel(), recovered = AppModel()
        idle.running = true; recovered.running = true
        idle.handleFrameFailure(CaptureError.noOverlap)
        recovered.handleFrameFailure(CaptureError.noOverlap)
        let raster = try Raster(width: 1, height: 1, bytes: [0, 0, 0, 255])
        let engine = try CaptureSession()
        let coverage = try await engine.accept(raster)
        recovered.showCoverage(coverage, frame: raster, time: 0)
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertTrue(idle.paused)
        XCTAssertTrue(idle.unresolved)
        XCTAssertFalse(recovered.paused)
        XCTAssertFalse(recovered.unresolved)
    }

    func testDiscardProtectionTracksSelectionCaptureAndExport() throws {
        let model = AppModel()
        model.bitmap = try Raster(width: 1, height: 1, bytes: [1, 2, 3, 255])
        model.selecting = true
        XCTAssertFalse(model.needsDiscardConfirmation)
        model.selecting = false
        XCTAssertTrue(model.needsDiscardConfirmation)
        model.bitmap = nil
        model.running = true
        XCTAssertTrue(model.needsDiscardConfirmation)
        model.running = false
        model.exporting = true
        XCTAssertTrue(model.needsDiscardConfirmation)
        model.exporting = false
        XCTAssertFalse(model.needsDiscardConfirmation)
        XCTAssertEqual(model.previewPageCount, 1)
    }

    func testQuitDuringFinalizationProtectsAnUndeliveredCapture() throws {
        let model = AppModel()
        model.busy = true
        XCTAssertFalse(model.needsDiscardConfirmation, "A window-list refresh holds no capture")
        model.finishing = true
        XCTAssertFalse(model.hasResult)
        XCTAssertTrue(model.needsDiscardConfirmation)
        model.bitmap = try Raster(width: 1, height: 1, bytes: [1, 2, 3, 255])
        model.finishing = false
        model.busy = false
        XCTAssertTrue(model.needsDiscardConfirmation, "The resulting preview is still unsaved")
    }

    func testAutomaticPreparationAllowsOneVerifiedFocusClickAndNoGraceAfterPosting() {
        var foreground = AutomaticPreparation(now: 0, needsFocus: false)
        XCTAssertFalse(foreground.consumeFocusClick(onTarget: true))
        var activated = AutomaticPreparation(now: 0, needsFocus: true)
        activated.observedForeground()
        XCTAssertFalse(activated.consumeFocusClick(onTarget: true))
        var preparation = AutomaticPreparation(now: 0, needsFocus: true)
        XCTAssertEqual(preparation.decide(at: 2, safe: true, targetExists: true), .wait)
        XCTAssertEqual(preparation.decide(at: 3, safe: false, targetExists: true), .wait)
        XCTAssertFalse(preparation.consumeFocusClick(onTarget: false))
        XCTAssertTrue(preparation.consumeFocusClick(onTarget: true))
        XCTAssertFalse(preparation.consumeFocusClick(onTarget: true))
        XCTAssertEqual(preparation.decide(at: 4, safe: true, targetExists: true), .proceed)
        XCTAssertEqual(preparation.decide(at: 4, safe: false, targetExists: false), .stop)
        XCTAssertEqual(preparation.decide(at: 10, safe: true, targetExists: true), .stop)
        preparation.didPost()
        XCTAssertFalse(preparation.consumeFocusClick(onTarget: true))
        XCTAssertEqual(preparation.decide(at: 4.01, safe: false, targetExists: true), .stop)
        XCTAssertEqual(preparation.decide(at: 20, safe: true, targetExists: true), .proceed)
    }

    func testSelectedWindowMustStillMatchIdentityBoundsAndVisibility() {
        let bounds = CGRect(x: -100, y: 10, width: 512, height: 600)
        let entry: [String: Any] = [
            kCGWindowNumber as String: UInt32(4), kCGWindowOwnerPID as String: pid_t(12),
            kCGWindowIsOnscreen as String: true, kCGWindowBounds as String: bounds.dictionaryRepresentation
        ]
        XCTAssertTrue(ScreenSource.matches(entry, id: 4, pid: 12, bounds: bounds))
        XCTAssertFalse(ScreenSource.matches(entry, id: 3, pid: 12, bounds: bounds))
        XCTAssertFalse(ScreenSource.matches(entry, id: 4, pid: 13, bounds: bounds))
        XCTAssertFalse(ScreenSource.matches(entry, id: 4, pid: 12, bounds: bounds.offsetBy(dx: 1, dy: 0)))
        var hidden = entry
        hidden[kCGWindowIsOnscreen as String] = false
        XCTAssertFalse(ScreenSource.matches(hidden, id: 4, pid: 12, bounds: bounds))
    }

    func testStreamCropUsesTopLeftPixelsAndPreservesAllFourChannels() throws {
        let pixels = (0..<120).flatMap { [UInt8($0), UInt8(120-$0), UInt8(39), UInt8(255)] }
        let source = try Raster(width: 10, height: 12, bytes: pixels)
        let ci = CIImage(cgImage: try source.image()).transformed(by: .init(translationX: 40, y: -10))
        let context = CIContext()
        let region = CGRect(x: 3, y: 2, width: 5, height: 3)
        let rect = try StreamReceiver.imageRect(for: region, extent: ci.extent)
        let rendered = try XCTUnwrap(context.createCGImage(ci, from: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
        XCTAssertEqual(try Raster(image: rendered), try source.crop(x: 3, y: 2, width: 5, height: 3))
        XCTAssertThrowsError(try StreamReceiver.imageRect(for: region.offsetBy(dx: -4, dy: 0), extent: ci.extent))
        XCTAssertTrue(ScreenSource.windowFits(width: 5120, height: 2880))
        XCTAssertFalse(ScreenSource.windowFits(width: Int.max, height: 2880))
    }

    func testHUDStaysOnTargetDisplayAndAvoidsBodyWhenSpaceExists() {
        let screen = CGRect(x: -1440, y: 30, width: 1440, height: 850)
        let body = CGRect(x: -800, y: 30, width: 800, height: 850)
        let size = CGSize(width: 410, height: 190)
        let panel = CGRect(origin: CaptureHUD.placement(in: screen, avoiding: body, size: size), size: size)
        XCTAssertTrue(screen.contains(panel))
        XCTAssertFalse(panel.intersects(body))
    }
}
