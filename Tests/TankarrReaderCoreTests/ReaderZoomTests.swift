import XCTest
@testable import TankarrReaderCore

final class ReaderZoomTests: XCTestCase {
    func testStepsMoveToTheNextLevelAndStayWithinBounds() {
        XCTAssertEqual(ReaderZoomSteps.zoomIn(from: 1, maximum: 5), 1.5)
        XCTAssertEqual(ReaderZoomSteps.zoomIn(from: 1.7, maximum: 5), 2)
        XCTAssertEqual(ReaderZoomSteps.zoomIn(from: 4.5, maximum: 5), 5)
        XCTAssertEqual(ReaderZoomSteps.zoomIn(from: 5, maximum: 5), 5)
        XCTAssertEqual(ReaderZoomSteps.zoomIn(from: 3, maximum: 4), 4)
        XCTAssertEqual(ReaderZoomSteps.zoomOut(from: 2.2, maximum: 5), 2)
        XCTAssertEqual(ReaderZoomSteps.zoomOut(from: 1.5, maximum: 5), 1)
        XCTAssertEqual(ReaderZoomSteps.zoomOut(from: 1, maximum: 5), 1)
    }

    func testScrollAndDoubleTapAreBounded() {
        XCTAssertGreaterThan(ReaderZoomSteps.scrolled(1, by: 30, maximum: 5), 1)
        XCTAssertEqual(ReaderZoomSteps.scrolled(1, by: -30, maximum: 5), 1)
        XCTAssertEqual(ReaderZoomSteps.scrolled(4.9, by: 500, maximum: 5), 5)
        XCTAssertEqual(ReaderZoomSteps.clamped(.nan, maximum: 5), 1)
        XCTAssertEqual(ReaderZoomSteps.doubleTapTarget(from: 1, maximum: 5), 2.5)
        XCTAssertEqual(ReaderZoomSteps.doubleTapTarget(from: 1, maximum: 2), 2)
        XCTAssertEqual(ReaderZoomSteps.doubleTapTarget(from: 1.8, maximum: 5), 1)
        XCTAssertEqual(ReaderZoomSteps.percentage(2.456), 246)
    }
}
