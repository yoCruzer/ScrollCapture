import Foundation
import Darwin

public struct Coverage: Sendable, Equatable {
    public let position: Int
    public let height: Int
    public let appended: Int
    public let seams: Int
    public let repeatedFrame: Bool
}

/// Serialized engine + immutable strips. A failed frame never mutates the confirmed ledger.
public actor CaptureSession {
    // A single unlinked file contains only committed RGBA rows. No screenshot
    // pathname survives a crash. The kernel closes the descriptor on process exit.
    private let handle: FileHandle
    private var stripCount = 0
    private var previous: Raster?
    private var position = 0
    private var height = 0
    private var width = 0
    private var seams = 0
    private var closed = false
    private var sealed = false
    public let maxPixels: Int

    public init(root: URL = FileManager.default.temporaryDirectory, maxPixels: Int = 128_000_000) throws {
        self.maxPixels = maxPixels
        let file = root.appendingPathComponent("ScrollCapture-\(UUID().uuidString).tmp")
        let fd = Darwin.open(file.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CaptureError.storage }
        guard unlink(file.path) == 0 else { Darwin.close(fd); throw CaptureError.storage }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    public func accept(_ frame: Raster, permit: CommitPermit = CommitPermit(), checkFreshness: @Sendable () throws -> Void = {}) throws -> Coverage {
        try permit.check()
        guard !closed, !sealed else { throw CancellationError() }
        guard frame.width * frame.height <= 8_000_000 else { throw CaptureError.resourceLimit }
        guard let previous else {
            guard frame.width * frame.height <= maxPixels else { throw CaptureError.resourceLimit }
            return try permit.commit {
                try checkFreshness()
                try append(frame, at: 0)
                self.previous = frame; width = frame.width; height = frame.height
                return Coverage(position: 0, height: height, appended: height, seams: 0, repeatedFrame: false)
            }
        }
        // A repaint of the last accepted pixels supplies no evidence of motion
        // or recovery. Leave both the position and the immutable strips alone.
        if frame == previous {
            return try permit.commit {
                try checkFreshness()
                return Coverage(position: position, height: height, appended: 0, seams: seams, repeatedFrame: true)
            }
        }
        let motion = try Registration.estimate(previous: previous, next: frame)
        let nextPosition = position + motion.dy
        guard nextPosition >= 0 else { throw CaptureError.noOverlap }
        let known = min(frame.height, height - nextPosition)
        guard known > 0 else { throw CaptureError.noOverlap }
        // Compare known coverage with immutable history, including after reverse movement.
        let history = try read(y: nextPosition, height: known)
        try Registration.validate(history, y: 0, frame, y: 0, rows: known)
        let added = max(0, nextPosition + frame.height - height)
        guard width * (height + added) <= maxPixels, stripCount < 4096 else { throw CaptureError.resourceLimit }
        return try permit.commit {
            try checkFreshness()
            if added > 0 { try append(frame.crop(y: frame.height-added, height: added), at: height) }
            position = nextPosition; height += added; self.previous = frame
            if added > 0 { seams += 1 }
            return Coverage(position: position, height: height, appended: added, seams: seams, repeatedFrame: false)
        }
    }
    private func append(_ raster: Raster, at y: Int) throws {
        guard !closed else { throw CancellationError() }
        let offset = UInt64(y * raster.width * 4)
        do {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: Data(raster.bytes))
            stripCount += 1
        } catch {
            try? handle.truncate(atOffset: offset)
            throw CaptureError.storage
        }
    }
    public func read(y: Int, height h: Int) throws -> Raster {
        guard !closed, width > 0, y >= 0, h > 0, y <= height, h <= height - y, h <= 65_536, h <= 40_000_000 / width else { throw CaptureError.invalidImage }
        let count = width*h*4
        try handle.seek(toOffset: UInt64(y*width*4))
        guard let bytes = try handle.read(upToCount: count), bytes.count == count else { throw CaptureError.storage }
        return try Raster(width: width, height: h, bytes: Array(bytes))
    }
    public func dimensions() -> (width: Int, height: Int) { (width,height) }
    @discardableResult public func seal() -> Int { sealed = true; previous = nil; return seams }

    /// A new directory is committed with a same-volume rename only after every part is encoded.
    /// Existing files/folders are never replaced. Failure removes only our unique staging directory.
    public func exportParts(parent: URL, name: String, partial: Bool, partPixels: Int = 8_000_000, range: Range<Int>? = nil, documentEnd: Bool = false) async throws -> URL {
        guard sealed, !closed, width > 0, height > 0, partPixels >= width,
              !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw CaptureError.storage }
        let fm = FileManager.default
        let range = range ?? 0..<height
        guard range.lowerBound >= 0, range.upperBound <= height, !range.isEmpty else { throw CaptureError.invalidImage }
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw CaptureError.storage }
        let stage = parent.appendingPathComponent(".ScrollCapture-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let partHeight = min(16_384, partPixels / width)
        var manifest: [[String: Any]] = []
        for y in stride(from: range.lowerBound, to: range.upperBound, by: partHeight) {
            await Task.yield()
            try Task.checkCancellation()
            guard !closed else { throw CancellationError() }
            let h = min(partHeight,range.upperBound-y), filename = String(format:"part-%04d.png",manifest.count+1)
            let raster = try read(y:y,height:h)
            let encoded = try raster.png()
            try encoded.write(to:stage.appendingPathComponent(filename),options:.atomic)
            manifest.append(["file":filename,"y":y-range.lowerBound,"height":h,"width":width])
        }
        let report: [String:Any] = ["schema":1,"width":width,"height":range.count,"sourceStartY":range.lowerBound,"integrity":partial ? "partial-unconfirmed-tail" : (documentEnd && range.upperBound == height ? "continuous-end-confirmed" : "continuous-user-ended"),
                                  "documentEndConfirmed":documentEnd && !partial && range.upperBound == height,"parts":manifest]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:stage.appendingPathComponent("manifest.json"),options:.atomic)
        await Task.yield()
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        try fm.moveItem(at:stage,to:destination)
        return destination
    }
    @discardableResult public func cancel() -> Bool {
        if closed { return true }
        closed = true; previous = nil
        do { try handle.close(); return true } catch { return false }
    }
}
