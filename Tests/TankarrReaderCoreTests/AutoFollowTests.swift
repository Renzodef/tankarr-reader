import XCTest
@testable import TankarrReaderCore

final class AutoFollowTests: XCTestCase {
    private func series(_ id: String, _ status: String?) -> LibrarySeries {
        LibrarySeries(id: id, title: id, description: "", authors: [], language: "en", booksCount: 1, coverPath: "", status: status)
    }

    func testFirstPassFollowsUnfinishedAndKeepsManualCompletedFollows() {
        let library = [series("a", "ongoing"), series("b", "completed"), series("c", nil), series("d", "hiatus")]
        let plan = AutoFollowPlan.make(library: library, followed: ["b", "d"], state: AutoFollowState())
        XCTAssertEqual(plan.follow, ["a", "c"])
        XCTAssertEqual(plan.unfollow, [])
        XCTAssertEqual(plan.state.autoFollowed, ["a", "c"])
        XCTAssertEqual(plan.state.lastStatus["b"], "completed")
    }

    func testSeriesBecomingCompletedIsUnfollowedAndResumingIsFollowedAgain() {
        var state = AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: AutoFollowState()).state
        let done = AutoFollowPlan.make(library: [series("a", "completed")], followed: ["a"], state: state)
        XCTAssertEqual(done.unfollow, ["a"])
        XCTAssertEqual(done.follow, [])
        state = done.state
        let resumed = AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: state)
        XCTAssertEqual(resumed.follow, ["a"])
    }

    func testManualUnfollowIsRespectedUntilTheStateChanges() {
        var state = AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: AutoFollowState()).state
        state = AutoFollowPlan.manualChange(state, series: "a", following: false, completed: false)
        XCTAssertEqual(AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: state).follow, [])
        state = AutoFollowPlan.make(library: [series("a", "completed")], followed: [], state: state).state
        XCTAssertEqual(AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: state).follow, ["a"])
    }

    func testManualFollowOfCompletedSeriesIsKept() {
        let state = AutoFollowPlan.make(library: [series("b", "completed")], followed: [], state: AutoFollowState()).state
        let plan = AutoFollowPlan.make(library: [series("b", "completed")], followed: ["b"], state: state)
        XCTAssertEqual(plan.unfollow, [])
    }
}
