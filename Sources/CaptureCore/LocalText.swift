import Foundation
import Vision

/// All boxes use the same top-left, source-pixel space, including after a crop.
public struct TextLine: Sendable, Equatable {
    public let text: String
    public let box: CGRect
    public init(_ text: String, _ box: CGRect) { self.text = text; self.box = box }
}

public struct Reading: Sendable {
    public struct Part: Sendable {
        public let rows: Range<Int>
        let input: Range<Int>
        var lines: [TextLine]?
    }
    public let parts: [Part]
    public let text: String
    public let review: Bool
    public var failed: [Range<Int>] { parts.filter { $0.lines == nil }.map(\.rows) }
    public var canDeliver: Bool { !review && failed.isEmpty && !text.isEmpty }
}

public enum LocalText {
    public typealias Read = @Sendable (Range<Int>) async throws -> Raster
    public typealias Recognize = @Sendable (Raster, Int) throws -> [TextLine]
    public enum Failure: Error { case unsupportedLanguages, capacity }

    public static func vision(_ raster: Raster, origin: Int) throws -> [TextLine] {
        try autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let languages = try request.supportedRecognitionLanguages()
            guard languages.contains("zh-Hans"), languages.contains("en-US") else { throw Failure.unsupportedLanguages }
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: raster.image(), orientation: .up).perform([request])
            return (request.results ?? []).compactMap { item in
                guard let value = item.topCandidates(1).first?.string,
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let box = VNImageRectForNormalizedRect(item.boundingBox, raster.width, raster.height)
                return TextLine(value, CGRect(x: box.minX, y: CGFloat(origin + raster.height) - box.maxY,
                                              width: box.width, height: box.height))
            }
        }
    }

    // A solid band can be cut safely. Otherwise leave context for both requests.
    static func safeCut(_ image: Raster) -> Int? {
        let stride = image.width * 4
        var run = 0, closest: Int?
        for y in 0..<image.height {
            let start = y * stride
            let row = image.bytes[start..<(start + stride)]
            let solid = row.dropFirst(4).elementsEqual(row.dropLast(4))
            run = solid ? (run > 0 && image.bytes[start..<(start+4)] == image.bytes[(start-stride)..<(start-stride+4)] ? run + 1 : 1) : 0
            let cut = y - 3
            if run >= 8 && abs(cut - image.height/2) < abs((closest ?? 0) - image.height/2) { closest = cut }
        }
        return closest
    }

    static func plan(width: Int, range: Range<Int>, read: Read) async throws -> [Reading.Part] {
        guard width > 0, width <= 16384, !range.isEmpty, range.lowerBound >= 0,
              range.count <= 128_000_000 / width else { throw Failure.capacity }
        // Aim for ~1 MP on narrow text and retain at least 1280 rows of
        // context on normal windows, subject to the existing wide-image cap.
        let step = min(2000, max(1280, 960_000 / width), 6_000_000 / width)
        var start = range.lowerBound, before = 0, parts = [Reading.Part]()
        while start < range.upperBound {
            try Task.checkCancellation()
            guard parts.count < 4096 else { throw Failure.capacity }
            var end = range.upperBound, after = 0
            if end - start > step + 128 {
                let candidate = start + step
                let band = (candidate-64)..<(candidate+64)
                if let cut = safeCut(try await read(band)) {
                    end = band.lowerBound + cut
                } else {
                    end = candidate; after = 80
                }
            }
            parts.append(.init(rows: start..<end, input: (start-before)..<(end+after)))
            start = end; before = after
        }
        return parts
    }

    public static func extract(width: Int, range: Range<Int>, read: Read, retry: Reading? = nil,
                               recognize: Recognize = vision,
                               progress: @Sendable (Int, Int) async -> Void = { _,_ in }) async throws -> Reading {
        var parts: [Reading.Part]
        if let retry { parts = retry.parts }
        else { parts = try await plan(width: width, range: range, read: read) }
        var total = 0
        for i in parts.indices {
            try Task.checkCancellation()
            await progress(i+1, parts.count)
            if parts[i].lines == nil {
                let input = parts[i].input
                do {
                    let pixels = try await read(input)
                    try Task.checkCancellation()
                    guard pixels.width == width, pixels.height == input.count else { throw CaptureError.invalidImage }
                    let lines = try recognize(pixels, input.lowerBound)
                    try Task.checkCancellation()
                    let owned = parts[i].rows
                    if !lines.contains(where: { (CGFloat(owned.lowerBound)..<CGFloat(owned.upperBound)).contains($0.box.midY) }) {
                        let first = (owned.lowerBound - input.lowerBound) * width * 4
                        let content = pixels.bytes[first..<(first + owned.count * width * 4)]
                        guard content.dropFirst(4).elementsEqual(content.dropLast(4)) else { throw CaptureError.invalidImage }
                    }
                    parts[i].lines = lines.sorted { $0.box.midY == $1.box.midY ? $0.box.minX < $1.box.minX : $0.box.midY < $1.box.midY }
                } catch is CancellationError { throw CancellationError() }
                catch let error as Failure { throw error }
                catch { parts[i].lines = nil }
            }
            total += parts[i].lines?.reduce(0) { $0 + $1.text.utf8.count + 1 } ?? 0
            guard total <= 8_000_000 else { throw Failure.capacity }
        }
        try Task.checkCancellation()
        return assemble(parts)
    }

    // Context from two requests can describe one printed row with different
    // word boundaries. Compare complete rows only when both horizontal extents
    // and the vertical location agree. Never normalize the delivered string.
    private static func visualRows(_ lines: [TextLine]) -> [TextLine] {
        let ordered = lines.sorted { $0.box.midY == $1.box.midY ? $0.box.minX < $1.box.minX : $0.box.midY < $1.box.midY }
        var rows = [TextLine](), group = [TextLine]()
        func render(_ items: [TextLine]) -> TextLine {
            let text = items.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator:" ")
            return TextLine(text, items.reduce(CGRect.null) { $0.union($1.box) })
        }
        for line in ordered {
            if let anchor = group.first {
                let a = anchor.box, b = line.box
                let overlap = min(a.maxY,b.maxY) - max(a.minY,b.minY)
                if overlap < 0.6 * min(a.height,b.height) || abs(a.midY-b.midY) > max(a.height,b.height)*0.45 {
                    rows.append(render(group)); group.removeAll(keepingCapacity:true)
                }
            }
            group.append(line)
        }
        if !group.isEmpty { rows.append(render(group)) }
        return rows
    }

    private static func overlaps(_ a: TextLine, _ b: TextLine) -> Bool {
        let box = a.box.intersection(b.box)
        return !box.isNull && box.height > min(a.box.height,b.box.height)*0.6
            && box.width > min(a.box.width,b.box.width)*0.6
    }

    private static func sameRow(_ a: TextLine, _ b: TextLine) -> Bool {
        let tolerance = max(2, min(a.box.height,b.box.height) * 0.4)
        guard abs(a.box.minX-b.box.minX) <= tolerance, abs(a.box.maxX-b.box.maxX) <= tolerance,
              abs(a.box.midY-b.box.midY) <= tolerance else { return false }
        return a.text.filter { !$0.isWhitespace } == b.text.filter { !$0.isWhitespace }
    }

    static func assemble(_ parts: [Reading.Part]) -> Reading {
        let grouped = parts.map { visualRows($0.lines ?? []) }
        var selected = [TextLine](), review = false
        for i in parts.indices {
            let p = parts[i]
            let lines = grouped[i]
            for line in lines {
                let owned = (CGFloat(p.rows.lowerBound)..<CGFloat(p.rows.upperBound)).contains(line.box.midY)
                if owned { selected.append(line); continue }
                // The other tile owns this location. If it missed the line or its
                // box drifted over the boundary, keep a candidate and require review.
                let neighbor = line.box.midY < CGFloat(p.rows.lowerBound) ? i-1 : i+1
                guard parts.indices.contains(neighbor) else { review = true; selected.append(line); continue }
                let other = parts[neighbor]
                let matches = grouped[neighbor].lazy.filter { overlaps($0,line) }.prefix(2)
                guard matches.count == 1, let match = matches.first, sameRow(match, line),
                      lines.lazy.filter({ overlaps($0,match) }).prefix(2).count == 1 else {
                    review = true; selected.append(line); continue
                }
                if (CGFloat(other.rows.lowerBound)..<CGFloat(other.rows.upperBound)).contains(match.box.midY) { continue }
                review = true
                if neighbor > i { selected.append(line) }
            }
            if i > 0, p.input.lowerBound < p.rows.lowerBound {
                let seam = CGFloat(p.rows.lowerBound)
                let previous = grouped[i-1]
                if lines.contains(where: { a in
                    a.box.midY >= seam && previous.contains { b in b.box.midY < seam && b.box.intersects(a.box) }
                }) { review = true }
            }
        }
        let rows = selected.sorted { $0.box.midY < $1.box.midY }.map(\.text)
        return Reading(parts: parts, text: rows.joined(separator: "\n"), review: review)
    }
}
