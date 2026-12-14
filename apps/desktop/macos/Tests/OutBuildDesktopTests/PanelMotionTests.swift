import XCTest
@testable import OutBuildDesktop

final class PanelMotionTests: XCTestCase {
    func testReduceMotionDisablesPanelAnimation() {
        XCTAssertNil(PanelMotion.animation(reduceMotion: true))
        XCTAssertNotNil(PanelMotion.animation(reduceMotion: false))
    }
}
