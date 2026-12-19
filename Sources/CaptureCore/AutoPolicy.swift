import Foundation

/// Input amplitude is never a position estimate. Only committed image coverage permits another step.
public struct AutoPolicy: Sendable {
    public enum Action: Equatable, Sendable { case send, wait, stop(String) }
    private let start: Double
    private var sentAt: Double?
    private var baseline = 0
    public private(set) var steps = 0
    public init(now: Double) { start = now }
    public func hasVerifiedProgress(height: Int, acceptedAt: Double) -> Bool {
        guard let sentAt else { return false }
        return height > baseline && acceptedAt > sentAt
    }

    public func evaluate(now: Double, height: Int, acceptedAt: Double, safeTarget: Bool) -> Action {
        guard safeTarget else { return .stop("目标、焦点或鼠标位置变化") }
        guard now-start < 120, steps < 80 else { return .stop("已达到自动模式时长或步数上限") }
        if let sentAt {
            if hasVerifiedProgress(height: height, acceptedAt: acceptedAt) && now-acceptedAt >= 0.5 { return .send }
            if now-sentAt >= 3 {
                return .stop("未得到已验证进展：可能未响应、加载中或接近底部；未确认文档尾部")
            } else { return .wait }
        }
        return .send
    }

    public mutating func didPost(at time: Double, height: Int) {
        baseline = height; sentAt = time; steps += 1
    }
}

/// First probe conservatively, then size the next request using measured image
/// progress. Scrollbar values only control inputs; they never extend the image.
public struct ScrollBarStep: Sendable {
    private let adaptive: Bool
    private var lastValue: Double?
    private var lastHeight = 0
    public init(adaptive: Bool = false) { self.adaptive = adaptive }

    public mutating func next(value: Double, height: Int, viewport: Int) -> Double {
        var increment = 0.003
        if let lastValue, value > lastValue, height > lastHeight {
            let fraction = adaptive ? 0.50 : 0.20
            increment = min(adaptive ? 0.25 : 0.03,
                            max(0.0001, (value - lastValue) * Double(viewport) * fraction / Double(height - lastHeight)))
        }
        lastValue = value
        lastHeight = height
        return min(1, value + increment)
    }
}
