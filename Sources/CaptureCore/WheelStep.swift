/// Estimate a request in points from the last measured change in image pixels.
/// The registration gate independently checks every motion, including the probe.
public struct WheelStep: Sendable {
    private var lastHeight: Int?
    private var lastRequest = 0
    public init() {}
    public mutating func next(height: Int, viewport: Int, scale: Double) -> Int32 {
        let points = Double(viewport) / max(1, scale)
        var request = min(120, max(8, points/5))
        if let lastHeight, height > lastHeight {
            let measured = Double(height - lastHeight)
            request = min(points*0.55, Double(lastRequest)*2, Double(lastRequest)*Double(viewport)*0.5/measured)
        }
        lastHeight = height
        lastRequest = max(1, Int(min(4096,request)))
        return Int32(lastRequest)
    }
}
