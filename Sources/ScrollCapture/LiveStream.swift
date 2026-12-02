import AppKit
@preconcurrency import ScreenCaptureKit
import CoreImage
import CaptureCore

struct CapturedFrame: Sendable {
    let sequence: UInt64
    let startupSuspensions: Int
    let raster: Raster
    let fullSize: CGSize
    let time: Double
    let contentRect: CGRect
    let scale: Double
    let contentScale: Double
}

/// Delegate callbacks run only on a private serial queue. AsyncStream holds at most one pending frame.
final class StreamReceiver: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let continuation: AsyncThrowingStream<CapturedFrame, Error>.Continuation
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var sequence: UInt64 = 0
    private var startupSuspensions = 0
    private let region: CGRect
    init(_ continuation: AsyncThrowingStream<CapturedFrame, Error>.Continuation, region: CGRect) {
        self.continuation = continuation
        self.region = region
    }
    static func imageRect(for region: CGRect, extent: CGRect) throws -> CGRect {
        guard region == region.integral, !region.isEmpty,
              CGRect(origin: .zero, size: extent.size).contains(region) else { throw CaptureError.geometryChanged }
        return CGRect(x: extent.minX + region.minX, y: extent.maxY - region.maxY, width: region.width, height: region.height)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { continuation.finish(throwing: error) }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        receive(sampleBuffer)
    }

    func receive(_ sampleBuffer: CMSampleBuffer) {
        guard sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int, let status = SCFrameStatus(rawValue:rawStatus) else {
            continuation.finish(throwing: CaptureError.invalidImage); return
        }
        // WindowServer can suspend a newly ordered window for a compositor turn.
        // Before a complete frame there is no confirmed coverage to interrupt.
        if status == .suspended && sequence == 0 {
            startupSuspensions += 1
            return
        }
        if status == .idle || status == .started { return }
        guard status == .complete, let pixelBuffer = sampleBuffer.imageBuffer else {
            continuation.finish(throwing:CaptureError.geometryChanged); return
        }
        do {
            let rect: CGRect?
            if let value = info[.contentRect] as? CGRect { rect = value }
            else if let dictionary = info[.contentRect] as? NSDictionary { rect = CGRect(dictionaryRepresentation:dictionary) }
            else { rect = nil }
            guard let rect, !rect.isEmpty, rect.origin.x.isFinite, rect.origin.y.isFinite,
                  rect.width.isFinite, rect.height.isFinite,
                  let scale = info[.scaleFactor] as? Double, scale.isFinite, scale > 0,
                  let contentScale = info[.contentScale] as? Double, contentScale.isFinite, contentScale > 0 else { throw CaptureError.geometryChanged }
            let ci = CIImage(cvPixelBuffer: pixelBuffer)
            guard let image = context.createCGImage(ci, from: try Self.imageRect(for: region, extent: ci.extent), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw CaptureError.invalidImage }
            let raster = try Raster(image: image)
            sequence += 1
            let frame = CapturedFrame(sequence: sequence, startupSuspensions: startupSuspensions, raster: raster, fullSize: ci.extent.size, time: sampleBuffer.presentationTimeStamp.seconds, contentRect: rect, scale: scale,contentScale:contentScale)
            continuation.yield(frame)
        } catch { continuation.finish(throwing: error) }
    }
}

@MainActor
final class LiveStream {
    let frames: AsyncThrowingStream<CapturedFrame, Error>
    private let receiver: StreamReceiver
    private let stream: SCStream
    private var startTask: Task<Void,Error>?
    private var stopTask: Task<Void,Never>?
    init(window: SCWindow, region: CGRect) throws {
        let pair = AsyncThrowingStream<CapturedFrame, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        frames = pair.stream; receiver = StreamReceiver(pair.continuation, region: region)
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = ScreenSource.configuration(filter)
        guard ScreenSource.windowFits(width: config.width, height: config.height) else { throw CaptureError.windowTooLarge }
        guard region.width * region.height <= 8_000_000 else { throw CaptureError.regionTooLarge }
        stream = SCStream(filter: filter, configuration: config, delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: DispatchQueue(label: "com.yocruzer.ScrollCapture.frames"))
    }
    func start() async throws {
        if let startTask { return try await startTask.value }
        let task = Task { @MainActor in
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
                stream.startCapture { error in
                    if let error { continuation.resume(throwing:error) } else { continuation.resume() }
                }
            }
        }
        startTask = task; try await task.value
    }
    func stop() async {
        receiver.continuation.finish()
        // A cancelled preparation cannot start a capture after its stop has already returned.
        if let startTask { _ = try? await startTask.value }
        if let stopTask { await stopTask.value; return }
        let task = Task { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void,Never>) in
                stream.stopCapture { _ in continuation.resume() }
            }
        }
        stopTask = task
        await task.value
    }
}
