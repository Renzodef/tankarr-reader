import XCTest
@testable import TankarrReaderCore

final class SeriesBookOrderTests: XCTestCase {
    func testDefaultsPutLatestFirstOnlyForUnfinishedSeries() {
        XCTAssertEqual(SeriesBookOrder.order(for: .completed, setting: ""), .oldestFirst)
        for status in [SeriesStatusFilter.ongoing, .hiatus, .cancelled, .unknown, .all] {
            XCTAssertEqual(SeriesBookOrder.order(for: status, setting: ""), .newestFirst)
        }
        XCTAssertEqual(SeriesBookOrder.newestFirst.arrange([1, 2, 3]), [3, 2, 1])
        XCTAssertEqual(SeriesBookOrder.oldestFirst.arrange([1, 2, 3]), [1, 2, 3])
    }

    func testOverridesAreStoredPerStateAndResetToDefault() {
        var setting = SeriesBookOrder.setting("", status: .completed, order: .newestFirst)
        XCTAssertEqual(setting, "completed=newestFirst")
        setting = SeriesBookOrder.setting(setting, status: .ongoing, order: .oldestFirst)
        XCTAssertEqual(SeriesBookOrder.order(for: .ongoing, setting: setting), .oldestFirst)
        XCTAssertEqual(SeriesBookOrder.order(for: .completed, setting: setting), .newestFirst)
        XCTAssertEqual(SeriesBookOrder.order(for: .hiatus, setting: setting), .newestFirst)
        setting = SeriesBookOrder.setting(setting, status: .completed, order: .oldestFirst)
        XCTAssertEqual(setting, "ongoing=oldestFirst")
        XCTAssertEqual(SeriesBookOrder.order(for: .ongoing, setting: "ongoing=garbage"), .newestFirst)
    }
}
