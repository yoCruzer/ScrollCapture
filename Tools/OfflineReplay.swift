import AppKit
import CaptureCore

// Developer-only independent ten-screen replay. No file or screen inputs.
// The ruler makes the row position unique even across two blank margins.
@main
struct OfflineReplay {
    @MainActor static func render() throws -> Raster {
        let width = 1000, height = 8000
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        for row in 1...200 {
            let text = row == 1 ? "开始阅读 FIRST" : row == 200 ? "阅读完毕 LAST" :
                row == 34 || row == 167 ? "请在前台登记" : row == 72 ? "本期变化 -3.25% 数量 420" :
                String(format:"记录 %03d   城市阅读室   ROOM %d", row, 1000+row)
            (text as NSString).draw(at:NSPoint(x:44,y:height-row*40+6),withAttributes:[.font:NSFont.systemFont(ofSize:22),.foregroundColor:NSColor.black])
            // side ruler for independent pixel correspondence
            for y in 0..<40 {
                NSColor(calibratedWhite:CGFloat((row*29+y*113)%233)/255,alpha:1).setFill()
                NSRect(x:825,y:height-row*40+y,width:12,height:1).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        let cg = NSBitmapImageRep(data:data)!.cgImage!
        return try Raster(image:cg).crop(x:32,y:1,width:839,height:7999)
    }

    static func main() async throws {
        let original = try render()
        for run in 1...6 {
            let session = try CaptureSession()
            let start = ProcessInfo.processInfo.systemUptime
            for i in 0...18 {
                let position = i*400
                let got = try await session.accept(original.crop(y:position,height:799))
                guard got.position == position, got.height == position+799 else { throw CaptureError.noOverlap }
            }
            _ = await session.seal()
            guard try await session.read(y:0,height:7999) == original else { throw CaptureError.invalidImage }
            let last = ProcessInfo.processInfo.systemUptime
            let result = try await LocalText.extract(width:839,range:0..<7999,read:{ rows in
                try await session.read(y:rows.lowerBound,height:rows.count)
            })
            let end = ProcessInfo.processInfo.systemUptime
            let lines = result.text.components(separatedBy:"\n").map { $0.filter { !$0.isWhitespace } }
            var differences = [Int]()
            for row in 1...200 {
                let expected: String
                switch row {
                case 1: expected = "开始阅读FIRST"
                case 34,167: expected = "请在前台登记"
                case 72: expected = "本期变化-3.25%数量420"
                case 200: expected = "阅读完毕LAST"
                default: expected = String(format:"记录%03d城市阅读室ROOM%d",row,1000+row)
                }
                if row > lines.count || lines[row-1] != expected { differences.append(row) }
            }
            print("run",run,"pixelExact",true,"OCR",end-last,"total",end-start,"rows",lines.count,
                  "differences",differences,"canDeliver",result.canDeliver,"closed",await session.cancel())
        }
    }
}
