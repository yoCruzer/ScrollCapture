import XCTest
import AppKit
@testable import ScrollCapture

final class QuickSelectionTests: XCTestCase {
    @MainActor func testInputBeforeFirstFrameInvalidatesSelection() async {
        let step = SelectionHandoff()
        let input = SelectionInput(counts:[1,2,3], pointer:.zero)
        step.begin(input)
        XCTAssertTrue(step.valid(input))
        XCTAssertFalse(step.valid(.init(counts:[2,2,3], pointer:.zero)))
        XCTAssertFalse(step.valid(.init(counts:[1,2,3], pointer:.init(x:1,y:0))))
        step.clear()
        XCTAssertFalse(step.valid(input))
    }
    @MainActor func testPassageSelectionUsesInjectedBoard() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let view = PassageView(frame:.zero)
        view.copyBoard = board
        view.string = "仅复制中间两字"
        view.setSelectedRange(NSRange(location:3,length:2))
        view.copy(nil)
        XCTAssertEqual(board.string(forType:.string),"中间")
    }
    func testSafariZeroPositionIsOnlyAProbe() {
        XCTAssertTrue(AccessibleScrollBar.canProbe(minimum:0, maximum:0, value:0, safari:true))
        XCTAssertFalse(AccessibleScrollBar.canProbe(minimum:0, maximum:0, value:0, safari:false))
        XCTAssertFalse(AccessibleScrollBar.canProbe(minimum:nil, maximum:0, value:0, safari:true))
        XCTAssertFalse(AccessibleScrollBar.canProbe(minimum:0, maximum:0, value:-1, safari:true))
    }
    @MainActor func testPointerIncludedAtBothDragDirections() async {
        let a = CGPoint(x:50,y:14), b = CGPoint(x:180,y:205)
        let size = CGSize(width:300,height:240), pixels = CGSize(width:600,height:480)
        let r = QuickSelection.region(a,b,size:size,pixels:pixels)
        XCTAssertEqual(r,CGRect(x:100,y:28,width:261,height:383))
        XCTAssertEqual(r,QuickSelection.region(b,a,size:size,pixels:pixels))
        XCTAssertNil(QuickSelection.region(a,a,size:size,pixels:pixels))
    }
    func testSafariRequiresMovingDocumentAndExactBottom() {
        let viewport = CGRect(x:50,y:100,width:900,height:600)
        func position(_ y: Double, _ height: Double, _ value: Double) -> BrowserScrollPosition {
            BrowserScrollPosition(viewport:viewport,page:CGRect(x:50,y:y,width:900,height:height),value:value)
        }
        let previous = position(-1700,3000,0.75)
        XCTAssertTrue(position(-2300,3000,1).ends(after:previous))
        XCTAssertFalse(position(-1700,3000,1).ends(after:previous))
        XCTAssertFalse(position(-2299,3000,1).ends(after:previous))
        XCTAssertFalse(position(-2300,3001,1).ends(after:previous))
        XCTAssertFalse(position(-2300,3000,1).ends(after:position(-2300,3000,1)))
        let cropped = CGRect(x:60,y:110,width:700,height:589)
        XCTAssertFalse(EndCheck(viewport:viewport,maximum:0,value:1,selected:cropped,
                                verifiedSteps:5,browserEnd:true).eligible)
    }
    func testOnlyVerifiedMotionWithKnownBottomAndCoveredEdgeIsEligible() {
        let view = CGRect(x:0,y:0,width:400,height:600)
        func end(_ max:Double?, _ value:Double, _ steps:Int, _ bottom:Double) -> Bool {
            EndCheck(viewport:view,maximum:max,value:value,selected:CGRect(x:5,y:0,width:200,height:bottom),verifiedSteps:steps).eligible
        }
        XCTAssertTrue(end(1,1,3,600))
        XCTAssertFalse(end(1,1,3,599))
        XCTAssertFalse(end(0,1,3,600))
        XCTAssertFalse(end(nil,1,3,600))
        XCTAssertFalse(end(1,0.99,3,600))
        XCTAssertFalse(end(1,1,0,600))
    }
}
