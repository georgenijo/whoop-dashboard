import XCTest
@testable import Coach

final class ChatScrollStateTests: XCTestCase {
    func testTerminalToolFailureIsVisibleWithoutErrorText() {
        var tool = LiveToolActivity(name: "query_sleep", stage: "Failed")
        tool.isComplete = true
        XCTAssertNil(tool.error)
        XCTAssertTrue(tool.hasFailed)
        tool.stage = "Complete"
        XCTAssertFalse(tool.hasFailed)
        tool.error = "Connection closed"
        XCTAssertTrue(tool.hasFailed)
    }

    func testReappearingConversationDoesNotRequestAnotherInitialJump() {
        let state = ChatScrollState()
        XCTAssertTrue(state.takeInitialPosition())
        state.viewportHeight = 500
        state.update(bottomEdge: 900)
        XCTAssertFalse(state.takeInitialPosition())
        XCTAssertFalse(state.isAtBottom)
        XCTAssertTrue(ChatScrollState().takeInitialPosition())
    }

    func testReadingOlderContentDoesNotFollowInsertedRows() {
        let state = ChatScrollState()
        state.viewportHeight = 500
        state.update(bottomEdge: 900)
        XCTAssertFalse(state.isAtBottom)
        state.update(bottomEdge: 1_100)
        XCTAssertFalse(state.isAtBottom)
        state.update(bottomEdge: 505)
        XCTAssertTrue(state.isAtBottom)
    }

    func testLatestReplyShowsAsSoonAsTheNewestLineGoesUnderTheComposer() {
        let state = ChatScrollState()
        state.viewportHeight = 500
        // At rest the end marker is on the composer's top edge.
        state.update(bottomEdge: 500)
        XCTAssertTrue(state.isAtBottom)
        state.update(bottomEdge: 500 + ChatScrollState.endSlack)
        XCTAssertTrue(state.isAtBottom, "a bounce is still the end")
        state.update(bottomEdge: 500 + ChatScrollState.endSlack + 1)
        XCTAssertFalse(state.isAtBottom)
        XCTAssertLessThan(ChatScrollState.endSlack, ChatView.endClearance,
                          "the arrow shows before the last line is fully under the bar")
    }

    func testKeyboardOrFoldResizeRecalculatesWithoutNewMarkerPosition() {
        let state = ChatScrollState()
        var clock = Date(timeIntervalSince1970: 0)
        state.now = { clock }
        var holds = 0
        state.onHoldBottom = { holds += 1 }
        state.viewportHeight = 650
        state.update(bottomEdge: 655)
        XCTAssertTrue(state.isAtBottom)
        // A reader at the end is taken back to it rather than told they left.
        state.viewportHeight = 350
        XCTAssertEqual(holds, 1)
        XCTAssertTrue(state.isAtBottom)
        // Once the hold has passed, the same viewport recalculates on its own.
        clock = clock.addingTimeInterval(5)
        state.update(bottomEdge: 655)
        XCTAssertFalse(state.isAtBottom)
        state.viewportHeight = 650
        XCTAssertTrue(state.isAtBottom)
    }

    func testMarkerCanArriveBeforeViewportMeasurement() {
        let state = ChatScrollState()
        state.update(bottomEdge: 900)
        state.viewportHeight = 500
        XCTAssertFalse(state.isAtBottom)
    }
}
