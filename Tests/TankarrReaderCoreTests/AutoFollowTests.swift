import XCTest
@testable import TankarrReaderCore

final class AutoFollowTests: XCTestCase {
    private func series(_ id: String, _ status: String?) -> LibrarySeries {
        LibrarySeries(id: id, title: id, description: "", authors: [], language: "en", booksCount: 1, coverPath: "", status: status)
    }

    func testFirstPassFollowsOnlyOngoingAndHiatusAndKeepsManualCompletedFollows() {
        let library = [series("a", "ongoing"), series("b", "completed"), series("c", nil), series("d", "hiatus"), series("e", "cancelled")]
        let plan = AutoFollowPlan.make(library: library, followed: ["b", "d"], state: AutoFollowState())
        XCTAssertEqual(plan.follow, ["a"])
        XCTAssertEqual(plan.unfollow, [])
        XCTAssertEqual(plan.state.autoFollowed, ["a"])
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

    func testAutoFollowedSeriesBecomingCancelledOrUnknownIsUnfollowed() {
        var state = AutoFollowPlan.make(library: [series("a", "hiatus")], followed: [], state: AutoFollowState()).state
        let cancelled = AutoFollowPlan.make(library: [series("a", "cancelled")], followed: ["a"], state: state)
        XCTAssertEqual(cancelled.unfollow, ["a"])
        XCTAssertEqual(cancelled.follow, [])
        state = cancelled.state
        let back = AutoFollowPlan.make(library: [series("a", "hiatus")], followed: [], state: state)
        XCTAssertEqual(back.follow, ["a"])
        state = back.state
        let unknown = AutoFollowPlan.make(library: [series("a", nil)], followed: ["a"], state: state)
        XCTAssertEqual(unknown.unfollow, ["a"])
        XCTAssertEqual(unknown.follow, [])
    }

    func testManualUnfollowIsRespectedUntilTheStateChanges() {
        var state = AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: AutoFollowState()).state
        state = AutoFollowPlan.manualChange(state, series: "a", following: false, autoFollowable: true)
        XCTAssertEqual(AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: state).follow, [])
        state = AutoFollowPlan.make(library: [series("a", "completed")], followed: [], state: state).state
        XCTAssertEqual(AutoFollowPlan.make(library: [series("a", "ongoing")], followed: [], state: state).follow, ["a"])
    }

    func testManualFollowOfCompletedSeriesIsKept() {
        let state = AutoFollowPlan.make(library: [series("b", "completed")], followed: [], state: AutoFollowState()).state
        let plan = AutoFollowPlan.make(library: [series("b", "completed")], followed: ["b"], state: state)
        XCTAssertEqual(plan.unfollow, [])
    }

    func testManualFollowOfCancelledSeriesIsKept() {
        let state = AutoFollowPlan.make(library: [series("b", "cancelled")], followed: [], state: AutoFollowState()).state
        let plan = AutoFollowPlan.make(library: [series("b", "cancelled")], followed: ["b"], state: state)
        XCTAssertEqual(plan.unfollow, [])
        XCTAssertEqual(plan.follow, [])
    }
}
