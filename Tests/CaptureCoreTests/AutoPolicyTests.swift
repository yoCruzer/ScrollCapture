import XCTest
@testable import CaptureCore

final class AutoPolicyTests: XCTestCase {
    func testOnlyNewCommittedPixelsPermitNextInput() {
        var p = AutoPolicy(now:0)
        XCTAssertEqual(p.evaluate(now:0,height:200,acceptedAt:-1,safeTarget:true),.send)
        p.didPost(at: 0, height: 200)
        XCTAssertEqual(p.evaluate(now:1,height:200,acceptedAt:0.8,safeTarget:true),.wait)
        XCTAssertEqual(p.evaluate(now:1.1,height:240,acceptedAt:-1,safeTarget:true),.wait)
        XCTAssertEqual(p.evaluate(now:1.2,height:240,acceptedAt:1,safeTarget:true),.wait)
        XCTAssertEqual(p.evaluate(now:1.6,height:240,acceptedAt:1,safeTarget:true),.send)
    }
    func testNoProgressNeverMeansBottomAndFocusFailsImmediately() {
        var p = AutoPolicy(now:0)
        p.didPost(at: 0, height: 200)
        if case .stop(let reason) = p.evaluate(now:3,height:200,acceptedAt:2,safeTarget:true) { XCTAssertTrue(reason.contains("未确认")) } else { XCTFail() }
        if case .stop = p.evaluate(now:1,height:400,acceptedAt:0.5,safeTarget:false) {} else { XCTFail() }
    }
    func testCaptureBetweenDecisionAndDeliveryDoesNotAuthorizeNextStep() {
        var policy = AutoPolicy(now: 100)
        XCTAssertEqual(policy.evaluate(now: 100, height: 400, acceptedAt: 99, safeTarget: true), .send)
        policy.didPost(at: 100.020, height: 400)
        XCTAssertEqual(policy.evaluate(now: 100.8, height: 430, acceptedAt: 100.010, safeTarget: true), .wait)
        XCTAssertEqual(policy.evaluate(now: 100.9, height: 430, acceptedAt: 100.1, safeTarget: true), .send)
    }

    func testAXCanRenderBeforeSynchronousDeliveryReturns() {
        var policy = AutoPolicy(now: 100)
        policy.didPost(at: 100, height: 400)
        XCTAssertFalse(policy.hasVerifiedProgress(height: 420, acceptedAt: 99.99))
        XCTAssertTrue(policy.hasVerifiedProgress(height: 420, acceptedAt: 100.025))
        XCTAssertEqual(policy.evaluate(now: 100.080, height: 420, acceptedAt: 100.025, safeTarget: true), .wait)
    }

    func testScrollbarUsesMeasuredDisplacementAndClampsTheRequestedValue() {
        var step = ScrollBarStep()
        XCTAssertEqual(step.next(value: 0.2, height: 400, viewport: 400), 0.203, accuracy: 0.000001)
        XCTAssertEqual(step.next(value: 0.203, height: 430, viewport: 400), 0.211, accuracy: 0.000001)
        XCTAssertEqual(step.next(value: 0.999, height: 520, viewport: 400), 1)
        XCTAssertEqual(step.next(value: 1, height: 521, viewport: 400), 1)
    }

    func testBoundedStepsAndDuration() {
        var p = AutoPolicy(now:0)
        for i in 0..<80 {
            XCTAssertEqual(p.evaluate(now:Double(i),height:200+i,acceptedAt:Double(i)-0.5,safeTarget:true),.send)
            p.didPost(at: Double(i), height: 200+i)
        }
        if case .stop = p.evaluate(now:80,height:280,acceptedAt:79.5,safeTarget:true) {} else { XCTFail() }
        let q = AutoPolicy(now:0)
        if case .stop = q.evaluate(now:120,height:100,acceptedAt:0,safeTarget:true) {} else { XCTFail() }
    }
}
