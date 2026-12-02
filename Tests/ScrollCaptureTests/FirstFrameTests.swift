import CoreMedia
import CoreVideo
import ScreenCaptureKit
import XCTest
@testable import ScrollCapture

@MainActor
final class FirstFrameTests: XCTestCase {
    // Real CoreMedia attachment dictionaries exercise the same parser as live SCStream callbacks.
    private func sample(_ status: SCFrameStatus, pixels: Bool = false) throws -> CMSampleBuffer {
        var buffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: 1, timescale: 5),
                                        decodeTimeStamp: .invalid)
        if pixels {
            var pixelBuffer: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            XCTAssertEqual(CVPixelBufferCreate(nil, 32, 64, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer), kCVReturnSuccess)
            let image = try XCTUnwrap(pixelBuffer)
            var format: CMVideoFormatDescription?
            XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format), noErr)
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: try XCTUnwrap(format),
                                                                    sampleTiming: &timing, sampleBufferOut: &buffer), noErr)
        } else {
            XCTAssertEqual(CMSampleBufferCreateReady(allocator: nil, dataBuffer: nil, formatDescription: nil, sampleCount: 1,
                                                     sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                     sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer), noErr)
        }
        let result = try XCTUnwrap(buffer)
        let attachments = try XCTUnwrap(CMSampleBufferGetSampleAttachmentsArray(result, createIfNecessary: true))
        let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: NSMutableDictionary.self)
        dict[SCStreamFrameInfo.status] = status.rawValue
        if pixels {
            dict[SCStreamFrameInfo.contentRect] = CGRect(x: 0, y: 0, width: 32, height: 64).dictionaryRepresentation
            dict[SCStreamFrameInfo.scaleFactor] = 1.0
            dict[SCStreamFrameInfo.contentScale] = 1.0
        }
        return result
    }

    func testStartupNotificationsThenCompleteDeliverExactlyOneFirstFrame() async throws {
        let pair = AsyncThrowingStream<CapturedFrame, Error>.makeStream()
        let receiver = StreamReceiver(pair.continuation, region: CGRect(x: 0, y: 0, width: 32, height: 64))
        for status in [SCFrameStatus.suspended, .started, .idle, .suspended] {
            receiver.receive(try sample(status))
        }
        receiver.receive(try sample(.complete, pixels: true))
        pair.continuation.finish()
        var frames: [CapturedFrame] = []
        for try await frame in pair.stream { frames.append(frame) }
        XCTAssertEqual(frames.map(\.sequence), [1])
        XCTAssertEqual(frames.first?.raster.height, 64)
        XCTAssertEqual(frames.first?.startupSuspensions, 2)
    }

    func testSuspensionAfterFirstFrameAndTerminalStartupStatesStillStopStream() async throws {
        for (firstImage, terminal) in [(true, SCFrameStatus.suspended), (false, .stopped), (false, .blank), (false, .complete)] {
            let pair = AsyncThrowingStream<CapturedFrame, Error>.makeStream()
            let receiver = StreamReceiver(pair.continuation, region: CGRect(x: 0, y: 0, width: 32, height: 64))
            if firstImage { receiver.receive(try sample(.complete, pixels: true)) }
            receiver.receive(try sample(terminal))
            receiver.receive(try sample(.complete, pixels: true))
            pair.continuation.finish()
            var sequences: [UInt64] = []
            do {
                for try await frame in pair.stream { sequences.append(frame.sequence) }
                XCTFail("Expected terminal status")
            } catch {
                XCTAssertEqual(sequences, firstImage ? [1] : [])
            }
        }
    }
}
