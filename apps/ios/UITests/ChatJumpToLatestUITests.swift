import XCTest

/// "Latest reply", the arrow floating over a conversation scrolled away from
/// its end, takes a tap and returns to the newest message. It once drew from
/// the composer's bar, outside the bar's frame, where no touch reached it.
///
/// Compact width (an iPhone, or the Duo folded), where a conversation is
/// opened from the list:
///
///     xcodebuild test -scheme CoachUI -destination 'id=<simulator>' -only-testing CoachUITests/ChatJumpToLatestUITests
final class ChatJumpToLatestUITests: CoachUITestCase {
    override var fixtures: String { "scale" }

    func testLatestReplyArrowReturnsToTheEnd() throws {
        let app = launch()
        press("Coach", in: app, by: false, round: 0)
        let conversation = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Easy week plan")).firstMatch
        guard conversation.waitForExistence(timeout: 10), conversation.isHittable else {
            throw XCTSkip("the conversation list is a hidden sidebar at this width")
        }
        conversation.tap()

        let composer = app.descendants(matching: .any)["chat-message-input"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10), "the conversation never opened")
        let arrow = app.buttons["chat-jump-to-latest"]
        XCTAssertFalse(arrow.exists, "a conversation opens on its newest message")

        app.swipeDown(velocity: .fast)
        XCTAssertTrue(arrow.waitForExistence(timeout: 5), "no arrow after scrolling away from the end")
        XCTAssertTrue(arrow.isHittable)
        arrow.tap()

        XCTAssertTrue(arrow.waitForNonExistence(timeout: 5), "the tap did not return to the newest message")
    }
}
