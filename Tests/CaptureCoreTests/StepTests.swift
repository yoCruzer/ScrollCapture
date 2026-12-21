import XCTest
@testable import CaptureCore

final class StepTests: XCTestCase {
    func testStepUsesPixelsButRequestsPoints() {
        var step = WheelStep()
        XCTAssertEqual(step.next(height: 800, viewport: 800, scale: 2), 80)
        XCTAssertEqual(step.next(height: 960, viewport: 800, scale: 2), 160)
        XCTAssertEqual(step.next(height: 1280, viewport: 800, scale: 2), 200)
        XCTAssertLessThan(step.next(height: 1800, viewport: 800, scale: 2), 200)
    }
    func testAdaptiveNormalizedStepAndEndpoint() {
        var step = ScrollBarStep(adaptive:true)
        XCTAssertEqual(step.next(value:0, height:800, viewport:800),0.003)
        XCTAssertEqual(step.next(value:0.003, height:824, viewport:800),0.053,accuracy:0.0001)
        XCTAssertEqual(step.next(value:0.99, height:1200, viewport:800),1)
    }
}
