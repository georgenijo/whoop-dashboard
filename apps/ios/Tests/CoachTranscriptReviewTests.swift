import SwiftUI
import XCTest
@testable import Coach

/// Review follow-ups on the transcript polish: a photo retry never overrides
/// Stop, the banner's Retry resumes a failed queue, chart tables stay
/// readable, the narration splitter leaves links and abbreviations whole, a
/// streamed catalog outage keeps Retry, and stacked work-log rows fit.
@MainActor
final class CoachTranscriptReviewTests: XCTestCase {

    // MARK: 1. Photo retry vs Stop

    /// The chat screen's queue, Stop and sending flag, driven the way
    /// `ChatView` drives them around a failed-turn retry.
    private final class Screen {
        var queue = ChatSendQueue<ChatDraft>()
        var stop = ChatStopState()
        var isSending = false
        var sent: [ChatDraft] = []

        var canSendNow: Bool { !queue.shouldQueueNewMessage(isSending: isSending, isRecovering: false) }
        var drains: Bool { queue.shouldDrain(isSending: isSending, isRecovering: false, isPreparingImages: false) }
    }

    /// Photos that finish loading only when the test says so.
    private final class SlowPhotos {
        private var continuation: CheckedContinuation<[PendingChatImage], Error>?
        var isWaiting: Bool { continuation != nil }

        func load() async throws -> [PendingChatImage] {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }

        func finish() {
            continuation?.resume(returning: [PendingChatImage(id: UUID(), jpegData: Data([1]), width: 1, height: 1)])
            continuation = nil
        }
    }

    private let question = ChatMessage(id: 3, role: .user, content: "How was my run just now", createdAt: .distantPast)

    private func startRetry(_ screen: Screen, _ photos: SlowPhotos) -> Task<FailedTurnRetryRun.Outcome, Never> {
        let epoch = screen.queue.epoch
        return Task { @MainActor in
            await FailedTurnRetryRun.run(
                question: question, queueEpochAtStart: epoch,
                loadImages: { try await photos.load() },
                queueEpoch: { screen.queue.epoch },
                canSendNow: { screen.canSendNow },
                send: { draft in
                    screen.isSending = true
                    if screen.queue.isEmpty { screen.queue.resume() }
                    screen.sent.append(draft)
                },
                enqueue: { draft, paused in
                    screen.queue.enqueue(draft)
                    if paused { screen.queue.pause() }
                })
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
        XCTAssertTrue(condition())
    }

    func testStopDuringPhotoLoadLeavesTheRetryPausedInTheQueue() async {
        let screen = Screen()
        let photos = SlowPhotos()
        let retry = startRetry(screen, photos)
        await waitUntil { photos.isWaiting }

        // While the photos load: another question is sent, then stopped.
        let other = UUID()
        screen.isSending = true
        screen.stop.turnStarted(other, threadId: 201, baselineMessageId: 1806)
        XCTAssertEqual(screen.stop.stop(queue: &screen.queue), .reread(threadId: 201))
        // The stopped reply unwinds: nothing is sending, the queue is empty but paused.
        screen.stop.turnEnded(other)
        screen.isSending = false
        XCTAssertTrue(screen.queue.isEmpty)
        XCTAssertTrue(screen.queue.isHalted)

        photos.finish()
        let outcome = await retry.value

        XCTAssertEqual(outcome, .queuedPaused)
        XCTAssertTrue(screen.sent.isEmpty, "the retry must not send by itself after a Stop")
        XCTAssertEqual(screen.queue.count, 1)
        XCTAssertTrue(screen.queue.isHalted)
        XCTAssertFalse(screen.drains, "it waits for Resume")
        XCTAssertFalse(screen.isSending, "the Stop's re-read is not displaced by a new turn")
    }

    func testRetryQueuesBehindAReplyThatStartedWhileLoading() async {
        let screen = Screen()
        let photos = SlowPhotos()
        let retry = startRetry(screen, photos)
        await waitUntil { photos.isWaiting }
        screen.isSending = true

        photos.finish()
        let outcome = await retry.value

        XCTAssertEqual(outcome, .queued)
        XCTAssertTrue(screen.sent.isEmpty)
        XCTAssertFalse(screen.queue.isHalted)
        screen.isSending = false
        XCTAssertTrue(screen.drains, "it sends once that reply finishes")
    }

    func testUninterruptedRetrySendsWithItsPhotos() async {
        let screen = Screen()
        let photos = SlowPhotos()
        let retry = startRetry(screen, photos)
        await waitUntil { photos.isWaiting }
        photos.finish()

        let outcome = await retry.value
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(screen.sent.map(\.text), ["How was my run just now"])
        XCTAssertEqual(screen.sent.first?.images.count, 1)
    }

    func testFailedPhotoLoadSendsNothing() async {
        let screen = Screen()
        struct Gone: Error {}
        let outcome = await FailedTurnRetryRun.run(
            question: question, queueEpochAtStart: 0,
            loadImages: { throw Gone() }, queueEpoch: { 0 }, canSendNow: { true },
            send: { screen.sent.append($0) }, enqueue: { draft, _ in screen.queue.enqueue(draft) })
        XCTAssertEqual(outcome, .photosFailed)
        XCTAssertTrue(screen.sent.isEmpty)
        XCTAssertTrue(screen.queue.isEmpty)
    }

    // MARK: 2. Banner Retry and a failed queued message

    func testBannerRetryResumesAFailedQueuedMessage() {
        // A failed queued send is back at the front of a halted queue.
        var queue = ChatSendQueue<ChatDraft>()
        queue.requeueFront(.init(id: UUID(), payload: ChatDraft(text: "queued", images: [])))
        queue.halt()
        XCTAssertEqual(ChatSendErrors.retryTarget(isSending: false, isRecovering: false, hasUnresolvedTurn: false,
                                                  queueIsEmpty: queue.isEmpty, composerCanSubmit: true),
                       .resumeQueue, "the failed queue goes first, even with a draft in the composer")
        XCTAssertEqual(ChatSendErrors.retryTarget(isSending: false, isRecovering: false, hasUnresolvedTurn: false,
                                                  queueIsEmpty: true, composerCanSubmit: true), .submitComposer)
        XCTAssertNil(ChatSendErrors.retryTarget(isSending: false, isRecovering: false, hasUnresolvedTurn: false,
                                                queueIsEmpty: true, composerCanSubmit: false))
        for (sending, recovering, unresolved) in [(true, false, false), (false, true, false), (false, false, true)] {
            XCTAssertNil(ChatSendErrors.retryTarget(isSending: sending, isRecovering: recovering, hasUnresolvedTurn: unresolved,
                                                    queueIsEmpty: false, composerCanSubmit: true))
        }
    }

    // MARK: 3. Chart tables stay readable

    func testTableFallbackKeepsEveryReadingReachable() {
        // A second series with too few readings forces the table.
        let block = ChartBlock(fallback: "Bar chart of something.", title: "Recovery and naps",
                               labels: ["Mon", "Tue", "Wed", "Thu", "Fri"],
                               series: [.init(id: "r", label: "Recovery", unit: "%", kind: "line", values: [1, 3, 2, 4, 5]),
                                        .init(id: "n", label: "Naps", unit: "min", kind: "bar", values: [nil, 20, nil, nil, nil])],
                               references: [], anomalies: [])
        XCTAssertNil(CoachChartPlan.ridges(block))
        XCTAssertEqual(CoachChartPlan.accessibility(block), .cells, "every cell, not a first/last/range summary")
    }

    func testRidgesSpeakOneSummary() {
        let block = ChartBlock(fallback: "Bar chart of something.", title: "Recovery",
                               labels: ["Mon", "Tue", "Wed", "Thu", "Fri"],
                               series: [.init(id: "r", label: "Recovery", unit: "%", kind: "line", values: [1, 3, 2, 4, 5])],
                               references: [], anomalies: [])
        guard case .summary(let label) = CoachChartPlan.accessibility(block) else { return XCTFail("ridges speak a summary") }
        XCTAssertEqual(label, "Recovery. Recovery: 1 % on Mon to 5 % on Fri, low 1, high 5.")
        XCTAssertFalse(label.contains("Bar chart"))
    }

    // MARK: 4. Splitter leaves links and abbreviations whole

    func testSplitterLeavesLinksAndAbbreviationsWhole() {
        let keep = [
            "Open https://example.com/notes.Loading for details.",
            "Open example.com/notes.Loading for details.",
            "Check www.example.com.Loading for details.",
            "Mail coach@example.com.Loading your data.",
            "Inspect fig.One before continuing.",
            "See the approx.Total for this week.",
            "We ran.Then rested.",
            "Ok now.Loading",
        ]
        for text in keep {
            XCTAssertEqual(CoachNarration.splitGlued(text), [text], text)
        }
        // The stored glued notes still split.
        XCTAssertEqual(CoachNarration.splitGlued("Checking your latest Whoop readiness data.Loading Whoop tool schemas to check your data.Fetching your recent recovery, sleep, strain, and workout snapshot."), [
            "Checking your latest Whoop readiness data.",
            "Loading Whoop tool schemas to check your data.",
            "Fetching your recent recovery, sleep, strain, and workout snapshot.",
        ])
    }

    // MARK: 5. Streamed catalog outage keeps Retry

    func testStreamedCatalogOutageIsTransientButAGoneModelIsNot() throws {
        let data = Data(#"{"kind":"upstream_error","message":"Anthropic model discovery is unavailable. Try again shortly.","reason":"model_unavailable","provider":"anthropic","status":503}"#.utf8)
        guard case .error(let kind, let message, let origin, let reason, let provider, let status)? =
                try ChatService.decodeEvent("error", data, JSONDecoder()) else { return XCTFail("not an error event") }
        XCTAssertEqual(status, 503)
        let outage = ChatSendErrors.streamed(kind: kind, message: message, reason: reason, origin: origin,
                                             provider: provider, status: status)
        XCTAssertEqual(outage.actions, [.retry])
        XCTAssertTrue(outage.message.hasPrefix("Coach couldn’t check which Anthropic models are available."))

        let gone = ChatSendErrors.streamed(kind: "upstream_error", message: "Model gone.", reason: "model_unavailable",
                                           origin: nil, provider: "anthropic", status: 422)
        XCTAssertEqual(gone.actions, [])
        XCTAssertTrue(gone.message.hasPrefix("That model isn’t available right now."))
    }

    // MARK: 6. Stacked work-log rows fit at the largest text size

    func testWorkLogRowsFitANarrowColumnAtTheLargestTextSize() {
        let calls: [CoachReadSummary.Call] = [
            .init(name: "save_workout_plan", rows: nil, durationMs: 61_500),
            .init(name: "query_journal", rows: 12_345, durationMs: 12_400),
            .init(name: "query_daily_snapshot", rows: 30, durationMs: 400),
            .init(name: "query_recovery", rows: 30, durationMs: 1_500),
        ]
        for width: CGFloat in [180, 240] {
            let view = CoachReadLines(calls: calls)
                .environment(\.dynamicTypeSize, .accessibility5)
            let host = UIHostingController(rootView: view)
            let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(size.width, width + 0.5, "rows overflow a \(width) pt column")
        }
    }
}
