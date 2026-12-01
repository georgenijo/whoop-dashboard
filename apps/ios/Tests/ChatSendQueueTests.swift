import XCTest
@testable import Coach

final class ChatSendQueueTests: XCTestCase {
    func testDrainsInOrderOneAtATime() {
        var queue = ChatSendQueue<String>()
        queue.enqueue("a")
        queue.enqueue("b")
        XCTAssertFalse(queue.shouldDrain(isSending: true, isRecovering: false, isPreparingImages: false))
        XCTAssertFalse(queue.shouldDrain(isSending: false, isRecovering: true, isPreparingImages: false))
        XCTAssertTrue(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
        XCTAssertEqual(queue.popNext()?.payload, "a")
        XCTAssertEqual(queue.popNext()?.payload, "b")
        XCTAssertNil(queue.popNext())
        XCTAssertFalse(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
    }

    func testHaltedQueueDoesNotDrainUntilResumed() {
        var queue = ChatSendQueue<String>()
        queue.enqueue("a")
        queue.halt()
        XCTAssertTrue(queue.isHalted)
        XCTAssertFalse(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
        queue.resume()
        XCTAssertTrue(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
    }

    func testHaltOnEmptyQueueIsNoOpAndEmptyingClearsHalt() {
        var queue = ChatSendQueue<String>()
        queue.halt()
        XCTAssertFalse(queue.isHalted)
        let id = queue.enqueue("a")
        queue.halt()
        queue.remove(id)
        XCTAssertFalse(queue.isHalted)
        XCTAssertTrue(queue.isEmpty)
    }

    func testRemoveOnlyDropsTheChosenMessage() {
        var queue = ChatSendQueue<String>()
        queue.enqueue("a")
        let b = queue.enqueue("b")
        queue.enqueue("c")
        queue.remove(b)
        XCTAssertEqual(queue.items.map(\.payload), ["a", "c"])
    }

    func testFailedMessageReturnsToFrontKeepingOrder() {
        var queue = ChatSendQueue<String>()
        queue.enqueue("a")
        queue.enqueue("b")
        let first = queue.popNext()!
        queue.requeueFront(first)
        queue.halt()
        XCTAssertEqual(queue.items.map(\.payload), ["a", "b"])
        XCTAssertTrue(queue.isHalted)
    }

    func testNewMessagesQueueWhileBusyOrWhileOthersWait() {
        var queue = ChatSendQueue<String>()
        XCTAssertFalse(queue.shouldQueueNewMessage(isSending: false, isRecovering: false))
        XCTAssertTrue(queue.shouldQueueNewMessage(isSending: true, isRecovering: false))
        XCTAssertTrue(queue.shouldQueueNewMessage(isSending: false, isRecovering: true))
        queue.enqueue("a")
        queue.halt()
        XCTAssertTrue(queue.shouldQueueNewMessage(isSending: false, isRecovering: false))
    }

    func testFailurePlacement() {
        var queue = ChatSendQueue<String>()
        XCTAssertEqual(queue.failurePlacement(fromQueue: false, composerIsEmpty: true), .composer)
        XCTAssertEqual(queue.failurePlacement(fromQueue: false, composerIsEmpty: false), .queueFront)
        XCTAssertEqual(queue.failurePlacement(fromQueue: true, composerIsEmpty: true), .queueFront)
        queue.enqueue("later")
        XCTAssertEqual(queue.failurePlacement(fromQueue: false, composerIsEmpty: true), .queueFront)
    }

    func testComposerCanSubmitWhileReplyRuns() {
        XCTAssertTrue(ChatComposerRules.canSubmit(text: "next", imageCount: 0, isPreparingImages: false))
        XCTAssertTrue(ChatComposerRules.canSubmit(text: " ", imageCount: 1, isPreparingImages: false))
        XCTAssertFalse(ChatComposerRules.canSubmit(text: " ", imageCount: 0, isPreparingImages: false))
        XCTAssertFalse(ChatComposerRules.canSubmit(text: "x", imageCount: 0, isPreparingImages: true))
    }

    func testEpochChangesOnHaltAndClearOnly() {
        var queue = ChatSendQueue<String>()
        let start = queue.epoch
        queue.enqueue("a")
        queue.resume()
        XCTAssertEqual(queue.epoch, start)
        queue.halt()
        XCTAssertEqual(queue.epoch, start + 1)
        queue.clear()
        XCTAssertEqual(queue.epoch, start + 2)
    }
}
