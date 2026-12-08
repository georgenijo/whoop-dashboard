import XCTest
@testable import Coach

final class ScreenTrackerTests: XCTestCase {
    func testStartsOnTheTodayRoot() {
        XCTAssertEqual(ScreenTracker().snapshot(), .init(screen: "today", pose: "unknown"))
    }

    func testEachTabHasARoot() {
        let tracker = ScreenTracker()
        for (tab, root) in [("today", "today"), ("coach", "coach.list"), ("activity", "activity.log"), ("plans", "plans")] {
            tracker.select(tab: tab)
            XCTAssertEqual(tracker.snapshot().screen, root)
        }
    }

    func testPushedScreenWinsUntilItLeaves() {
        let tracker = ScreenTracker()
        tracker.select(tab: "activity")
        tracker.enter("activity.log", tab: "activity")
        tracker.enter("activity.run", tab: "activity")
        XCTAssertEqual(tracker.snapshot().screen, "activity.run")
        tracker.leave("activity.run", tab: "activity")
        XCTAssertEqual(tracker.snapshot().screen, "activity.log")
    }

    func testAScreenInAnotherTabNeverRenamesTheSelectedOne() {
        let tracker = ScreenTracker()
        tracker.select(tab: "plans")
        tracker.enter("activity.year", tab: "activity")
        XCTAssertEqual(tracker.snapshot().screen, "plans")
        tracker.select(tab: "activity")
        XCTAssertEqual(tracker.snapshot().screen, "activity.year", "the pushed page is still there on return")
    }

    func testEnterTwiceAndLeaveWithoutEnterAreHarmless() {
        let tracker = ScreenTracker()
        tracker.select(tab: "coach")
        tracker.enter("coach.chat", tab: "coach")
        tracker.enter("coach.chat", tab: "coach")
        tracker.leave("coach.list", tab: "coach")
        XCTAssertEqual(tracker.snapshot().screen, "coach.chat")
        tracker.leave("coach.chat", tab: "coach")
        XCTAssertEqual(tracker.snapshot().screen, "coach.list")
    }

    func testEnterWithoutATabUsesTheSelectedOneAndReportsIt() {
        let tracker = ScreenTracker()
        tracker.select(tab: "today")
        XCTAssertEqual(tracker.enter("activity.run"), "today")
        XCTAssertEqual(tracker.snapshot().screen, "activity.run")
    }

    func testPoseNames() {
        XCTAssertEqual(PaneGeometry.Pose.folded.telemetryName, "folded")
        XCTAssertEqual(PaneGeometry.Pose.portrait.telemetryName, "inner-portrait")
        XCTAssertEqual(PaneGeometry.Pose.landscape.telemetryName, "inner-landscape")
        let tracker = ScreenTracker()
        tracker.setPose("folded")
        XCTAssertEqual(tracker.snapshot().pose, "folded")
    }

    func testReadableFromManyThreads() {
        let tracker = ScreenTracker()
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            tracker.enter("s\(i % 5)", tab: "coach")
            _ = tracker.snapshot()
            tracker.leave("s\(i % 5)", tab: "coach")
        }
        tracker.select(tab: "coach")
        XCTAssertEqual(tracker.snapshot().screen, "coach.list")
    }
}
