import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Narration folding, comparison phrasing, the model line's contrast, Stop,
/// and which failures reach `api_failure`.
final class CoachStreamFixesTests: XCTestCase {

    // MARK: Narration folds into the work log

    func testNarrationBeforeAToolBecomesANote() {
        var stream = CoachStreamText()
        stream.append("Checking X.")
        stream.toolStarted()
        stream.append("Answer")
        XCTAssertEqual(stream.text, "Answer")
        XCTAssertEqual(stream.notes, ["Checking X."])
    }

    func testParagraphedNarrationAndAnAnswerThatOpensWithABlankLine() {
        var stream = CoachStreamText()
        stream.append("Checking A.")
        stream.append("\n\nLoading B.")
        stream.toolStarted()
        stream.append("\n\nRecovery is 81%.")
        stream.append(" HRV is up.")
        XCTAssertEqual(stream.text, "Recovery is 81%. HRV is up.")
        XCTAssertEqual(stream.notes, ["Checking A.", "Loading B."])
    }

    func testLeadingWhitespaceSplitAcrossDeltasIsDropped() {
        var stream = CoachStreamText()
        stream.append("\n")
        XCTAssertEqual(stream.text, "")
        stream.append("\nAnswer")
        XCTAssertEqual(stream.text, "Answer")
    }

    func testIndentationAtTheStartOfAnAnswerIsKept() {
        var stream = CoachStreamText()
        stream.append("Checking.")
        stream.toolStarted()
        stream.append("\n\n  ")
        XCTAssertEqual(stream.text, "  ")
        XCTAssertFalse(stream.hasVisibleText, "indentation alone draws nothing yet")
        stream.append("  let x = 1\n")
        XCTAssertEqual(stream.text, "    let x = 1\n")
        XCTAssertTrue(stream.hasVisibleText)

        var tabs = CoachStreamText()
        tabs.append("\r\n\tcode")
        XCTAssertEqual(tabs.text, "\tcode")
    }

    func testAnswerKeepsItsOwnParagraphs() {
        var stream = CoachStreamText()
        stream.append("First.\n\n")
        stream.append("Second.")
        XCTAssertEqual(stream.text, "First.\n\nSecond.")
        XCTAssertEqual(stream.notes, [])
    }

    func testSeveralToolsCollectNotesInOrderAndSkipSilence() {
        var stream = CoachStreamText()
        stream.append("Reading sleep.")
        stream.toolStarted()
        stream.toolStarted() // a second tool with nothing said between
        stream.append("  Now workouts.  ")
        stream.toolStarted()
        stream.append("Done.")
        XCTAssertEqual(stream.notes, ["Reading sleep.", "Now workouts."])
        XCTAssertEqual(stream.text, "Done.")
    }

    // MARK: Comparison phrasing

    private func item(_ label: String, _ current: Double?, _ baseline: Double?, _ delta: Double?,
                      _ unit: String, tone: String? = nil) -> Comparison.Item {
        Comparison.Item(label: label, current: current, baseline: baseline, delta: delta,
                        unit: unit, direction: (delta ?? 0) < 0 ? "down" : "up", tone: tone)
    }

    func testPercentDeltaIsPointsWithoutARelativePercent() {
        XCTAssertEqual(ComparisonFormat.delta(item("Recovery", 47, 63, -16, "%")), "-16 pts")
        XCTAssertEqual(ComparisonFormat.delta(item("Recovery", 64, 63, 1, "%")), "+1 pt")
    }

    func testOtherUnitsKeepTheRelativePercent() {
        XCTAssertEqual(ComparisonFormat.delta(item("HRV", 40, 38.3, 1.7, "ms")), "+1.7 · +4%")
        XCTAssertEqual(ComparisonFormat.delta(item("RHR", 61, 63.3, -2.3, "bpm")), "-2.3 · -4%")
        XCTAssertEqual(ComparisonFormat.delta(item("Strain", 4, 0, 4, "")), "+4")
        XCTAssertNil(ComparisonFormat.delta(item("Strain", 4, 0, nil, "")))
    }

    func testBaselineCarriesItsUnit() {
        XCTAssertEqual(ComparisonFormat.baseline(item("Recovery", 47, 63, -16, "%")), "vs 63%")
        XCTAssertEqual(ComparisonFormat.baseline(item("HRV", 40, 38.3, 1.7, "ms")), "vs 38.3 ms")
        XCTAssertEqual(ComparisonFormat.baseline(item("RHR", 61, 63.3, -2.3, "bpm")), "vs 63.3 bpm")
        XCTAssertEqual(ComparisonFormat.baseline(item("Strain", 12, 10, 2, "")), "vs 10")
        XCTAssertNil(ComparisonFormat.baseline(item("Strain", 12, nil, nil, "")))
    }

    func testPercentHugsTheValue() {
        XCTAssertTrue(ComparisonFormat.hugsValue("%"))
        XCTAssertFalse(ComparisonFormat.hugsValue("ms"))
        XCTAssertEqual(ComparisonFormat.withUnit("47", "%"), "47%")
        XCTAssertEqual(ComparisonFormat.withUnit("38.3", "ms"), "38.3 ms")
        XCTAssertEqual(ComparisonFormat.current(item("Recovery", 47, 63, -16, "%")), "47%")
        XCTAssertEqual(ComparisonFormat.current(item("HRV", 40, 38.3, 1.7, "ms")), "40")
        XCTAssertEqual(ComparisonFormat.current(item("HRV", nil, 38.3, nil, "ms")), "—")
    }

    private func decodeItem(_ json: String) throws -> Comparison.Item {
        try JSONDecoder().decode(Comparison.Item.self, from: Data(json.utf8))
    }

    func testToneIsOptionalAndUnknownTonesReadAsNone() throws {
        let base = #""label":"HRV","current":40,"baseline":38.3,"delta":1.7,"unit":"ms","direction":"up""#
        XCTAssertNil(try decodeItem("{\(base)}").tone)
        XCTAssertNil(try decodeItem("{\(base),\"tone\":null}").tone)
        XCTAssertEqual(try decodeItem("{\(base),\"tone\":\"positive\"}").tone, "positive")
        XCTAssertEqual(try decodeItem("{\(base),\"tone\":\"Warning\"}").tone, "warning")
        XCTAssertNil(try decodeItem("{\(base),\"tone\":\"glowing\"}").tone)
        XCTAssertNil(try decodeItem("{\(base),\"tone\":3}").tone, "a malformed tone never drops the row")
    }

    // MARK: Strip and comparison of the same metrics

    private func metric(_ label: String, _ value: Double?, _ unit: String, tone: String = "neutral") -> MetricStrip.Metric {
        MetricStrip.Metric(label: label, value: value, displayValue: value.map(CoachNumber.format) ?? "—",
                           unit: unit, direction: "flat", tone: tone)
    }

    private func strip(_ metrics: [MetricStrip.Metric]) -> CoachPresentationBlock {
        .metricStrip(MetricStrip(fallback: "strip", metrics: metrics))
    }

    private func comparison(_ items: [Comparison.Item]) -> CoachPresentationBlock {
        .comparison(Comparison(fallback: "comparison", title: "Today vs 30-day average", items: items))
    }

    private var todayStrip: CoachPresentationBlock {
        strip([metric("Recovery", 47, "%", tone: "warning"), metric("HRV", 40, "ms", tone: "positive"),
               metric("RHR", 61, "bpm", tone: "negative")])
    }

    func testRepeatedStripIsDroppedAndLendsItsTones() {
        let blocks: [CoachPresentationBlock] = [
            todayStrip,
            comparison([
                item(" recovery ", 47, 63, -16, "%"),
                item("HRV", 40.02, 38.3, 1.7, "ms", tone: "neutral"),
                item("rhr", 61, 63.3, -2.3, "BPM"),
                item("Sleep", 7, 7.5, -0.5, "h"),
            ]),
            .fallback("note"),
        ]
        let shown = CoachPresentationDedup.apply(blocks)
        XCTAssertEqual(shown.count, 2)
        guard case .comparison(let merged) = shown[0] else { return XCTFail("comparison first") }
        XCTAssertEqual(merged.items.map(\.tone), ["warning", "neutral", "negative", nil])
        XCTAssertEqual(shown[1], .fallback("note"))
    }

    func testStripStaysWhenTheComparisonMissesAMetric() {
        let blocks: [CoachPresentationBlock] = [
            strip([metric("Recovery", 47, "%", tone: "warning"), metric("Strain", 12, "")]),
            comparison([item("Recovery", 47, 63, -16, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
    }

    func testStripStaysBesideADifferentValueOfTheSameMetric() {
        // Today's 81% beside a weekly 70%: two facts, both shown, no tone moved.
        let blocks: [CoachPresentationBlock] = [
            strip([metric("Recovery", 81, "%", tone: "positive")]),
            comparison([item("Recovery", 70, 63, 7, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
    }

    func testStripStaysWhenTheComparisonHasNoCurrentValue() {
        let blocks: [CoachPresentationBlock] = [
            strip([metric("Recovery", 47, "%", tone: "warning")]),
            comparison([item("Recovery", nil, 63, nil, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
    }

    func testStripStaysWhenTheUnitsDiffer() {
        let blocks: [CoachPresentationBlock] = [
            strip([metric("Sleep", 7.5, "h", tone: "warning")]),
            comparison([item("Sleep", 7.5, 8, -0.5, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
        // A strip metric with no value never matches.
        let empty: [CoachPresentationBlock] = [
            strip([metric("Recovery", nil, "%")]), comparison([item("Recovery", 47, 63, -16, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(empty), empty)
    }

    func testStripWithoutAComparisonIsUntouched() {
        let blocks: [CoachPresentationBlock] = [strip([metric("Recovery", 47, "%", tone: "warning")])]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
    }

    // MARK: Model line contrast

    private func rgb(_ color: Color, dark: Bool) -> (Double, Double, Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    private func luminance(_ c: (Double, Double, Double)) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.0) + 0.7152 * channel(c.1) + 0.0722 * channel(c.2)
    }

    private func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let l1 = luminance(a), l2 = luminance(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Renders `view` on the canvas and returns the WCAG contrast of its
    /// strongest pixel (a glyph stem) against the canvas.
    @MainActor
    private func renderedContrast<V: View>(_ view: V, dark: Bool) throws -> Double {
        let canvas = rgb(Theme.Palette.canvas, dark: dark)
        let renderer = ImageRenderer(content: view
            .padding(8)
            .background(Theme.Palette.canvas)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var best = 1.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let pixel = (Double(pixels[index]) / 255, Double(pixels[index + 1]) / 255, Double(pixels[index + 2]) / 255)
            best = max(best, contrast(pixel, canvas))
        }
        return best
    }

    @MainActor
    func testDisabledModelLineStaysLegibleInBothAppearances() throws {
        var store = CoachModelStore(cache: .fallback)
        // The fallback (Claude) draws its maker's mark: a graphic, so WCAG's
        // 3:1 for non-text contrast applies.
        for dark in [false, true] {
            let disabled = try renderedContrast(CoachModelPicker(disabled: true, store: store), dark: dark)
            XCTAssertGreaterThanOrEqual(disabled, 3, "disabled model mark, \(dark ? "dark" : "light"): \(disabled):1")
            // The measurement is sensitive: the half fade this replaces fails it.
            let faded = try renderedContrast(CoachModelPicker(disabled: true, store: store).opacity(0.5), dark: dark)
            XCTAssertLessThan(faded, 3, "faded control, \(dark ? "dark" : "light")")
        }
        // A model with no known mark shows its name: text, so 4.5:1.
        var unmarked = CoachModelSelection.fallback
        unmarked.modelPref = "cursor:muse-spark-1-2"
        store = CoachModelStore(cache: unmarked)
        for dark in [false, true] {
            let disabled = try renderedContrast(CoachModelPicker(disabled: true, store: store), dark: dark)
            XCTAssertGreaterThanOrEqual(disabled, 4.5, "disabled model name, \(dark ? "dark" : "light"): \(disabled):1")
        }
    }

    // MARK: Composer: Send, Queue, Stop

    func testStopShowsWhileStreamingWithAnEmptyComposer() {
        XCTAssertEqual(ChatComposerRules.action(canSubmit: false, isBusy: true, canStop: true), .stop)
    }

    func testADraftWhileStreamingStillQueues() {
        XCTAssertEqual(ChatComposerRules.action(canSubmit: true, isBusy: true, canStop: true), .queue)
    }

    func testIdleComposerSends() {
        XCTAssertEqual(ChatComposerRules.action(canSubmit: true, isBusy: false, canStop: false), .send)
        XCTAssertEqual(ChatComposerRules.action(canSubmit: false, isBusy: false, canStop: false), .send)
        // Recovering a dropped reply is busy but has no stream to stop.
        XCTAssertEqual(ChatComposerRules.action(canSubmit: false, isBusy: true, canStop: false), .queue)
    }

    func testStoppedTurnKeepsTheQuestionAndThePartialAnswer() {
        let optimistic = UUID(), streaming = UUID()
        let earlier = ChatMessage(id: 4, role: .assistant, content: "Earlier", createdAt: .now)
        let rows: [ChatView.ChatRow] = [
            .persisted(earlier),
            .optimistic(id: optimistic, content: "Why?", attachments: []),
            .typing,
            .streaming(id: streaming, content: "Because"),
        ]
        let stopped = ChatView.stoppedRows(rows, optimisticId: optimistic, content: "Why?", images: [],
                                           partial: "Because", streamingId: streaming)
        XCTAssertEqual(stopped.count, 3)
        XCTAssertEqual(stopped[0], .persisted(earlier))
        XCTAssertEqual(stopped[1], .sent(id: optimistic, content: "Why?", attachments: []))
        guard case .completed(_, let reply) = stopped[2] else { return XCTFail("stopped reply") }
        XCTAssertEqual(reply.content, "Because")
        XCTAssertEqual(reply.status, .aborted)
        XCTAssertNil(reply.workLog, "stored like the server stores it: status only")
        XCTAssertEqual(CoachWorkLogView.sentence(for: reply.workLog, stopped: reply.status == .aborted), "Stopped early.")
    }

    func testStoppedLabelComesFromTheMessageStatusToo() {
        XCTAssertNil(CoachWorkLogView.sentence(for: nil))
        XCTAssertEqual(CoachWorkLogView.sentence(for: nil, stopped: true), "Stopped early.")
        let read = try? JSONDecoder().decode(CoachWorkLog.self, from: Data("""
        {"version":1,"status":"complete","duration_ms":10,"notes":[],"tools":[
          {"id":"t","name":"query_workouts","state":"complete","status":"ok","rows":3,"duration_ms":5}]}
        """.utf8))
        XCTAssertEqual(CoachWorkLogView.sentence(for: read, stopped: true), "Read 3 workouts. Stopped early.")
        XCTAssertEqual(CoachWorkLogView.sentence(for: read), "Read 3 workouts.")
    }

    private func message(_ id: Int, _ role: ChatMessage.Role, _ content: String = "x",
                         status: ChatMessage.Status = .complete) -> ChatMessage {
        ChatMessage(id: id, role: role, content: content, createdAt: Date(timeIntervalSince1970: 0), status: status)
    }

    func testHistoryNeverInfersAStopFromAnUnansweredQuestion() {
        // A max_tokens reply whose row is a hidden tool call, or an old row with
        // no blocks, leaves the question alone in history: not proof of a stop.
        let hidden = [message(1, .user), message(2, .assistant), message(3, .user)]
        XCTAssertEqual(ChatView.historyRows(hidden), hidden.map { .persisted($0) })
        var state = ChatStopState()
        XCTAssertEqual(state.placeholders(in: hidden), [])
    }

    // MARK: Stop: decision and markers

    private let done = ChatStreamEvent.done(reply: "Answer", workLog: nil, presentationBlocks: [])

    /// Feeds events the way ChatView's stream loop does: only admitted ones apply.
    private func deliver(_ events: [ChatStreamEvent], to state: inout ChatStopState) -> [ChatStreamEvent] {
        events.compactMap { state.admit($0) }
    }

    func testEventsDeliveredAfterStopCannotChangeARestoreDraftDecision() {
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        queue.enqueue("And tomorrow?")
        let turn = UUID()
        state.turnStarted(turn, threadId: nil, baselineMessageId: nil)

        // Stop runs after the stream resumed with the header but before its body.
        XCTAssertEqual(state.stop(queue: &queue), .restoreDraft)
        XCTAssertTrue(queue.isHalted, "queued messages pause the moment Stop is pressed")

        let applied = deliver([.threadId(42), .textDelta("More"), done], to: &state)
        XCTAssertTrue(applied.isEmpty, "the thread id, text and done of a stopped turn are all dropped")
        XCTAssertEqual(state.plan(for: turn), .restoreDraft)
        XCTAssertEqual(state.stop(queue: &queue), .restoreDraft, "pressing again keeps the first decision")
        XCTAssertTrue(state.markers.isEmpty, "no thread, so nothing to re-read or label")
        XCTAssertFalse(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false),
                       "a dropped done cannot let the queue send")
    }

    func testAThreadIdAppliedBeforeStopMeansARereadOfThatThread() {
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let turn = UUID()
        state.turnStarted(turn, threadId: nil, baselineMessageId: nil)
        XCTAssertEqual(deliver([.threadId(42), .textDelta("Part")], to: &state).count, 2)
        XCTAssertEqual(state.stop(queue: &queue), .reread(threadId: 42))
        XCTAssertTrue(deliver([done], to: &state).isEmpty)
        XCTAssertEqual(state.plan(for: turn), .reread(threadId: 42))
        state.turnEnded(turn)
        XCTAssertNil(state.plan(for: turn))
        XCTAssertNotNil(state.admit(.textDelta("next turn")), "a new turn's events apply again")
    }

    func testStopPausesAnEmptyQueueSoAFollowUpWaitsForResume() {
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let stopped = UUID()
        state.turnStarted(stopped, threadId: 7, baselineMessageId: 2)
        XCTAssertEqual(state.stop(queue: &queue), .reread(threadId: 7))
        XCTAssertTrue(queue.isHalted, "an empty queue pauses too")

        // Typed while the stopped send unwinds; then the send finishes.
        queue.enqueue("And tomorrow?")
        let outcome = ChatTurnOutcome.classify(stopped: state.plan(for: stopped),
                                               thrown: APIError.network(URLError(.cancelled)),
                                               sawDone: false, sawError: false)
        XCTAssertEqual(outcome, .stopped(.reread(threadId: 7)))
        state.turnEnded(stopped)
        XCTAssertFalse(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false),
                       "the follow-up has not sent")

        queue.resume()
        XCTAssertTrue(queue.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
        XCTAssertEqual(queue.popNext()?.payload, "And tomorrow?")

        // Resume starts a real new turn whose events apply.
        let next = UUID()
        state.turnStarted(next, threadId: 7, baselineMessageId: 3)
        XCTAssertEqual(deliver([.textDelta("Tomorrow"), done], to: &state).count, 2)
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: state.plan(for: next), thrown: nil,
                                                sawDone: true, sawError: false), .done)
    }

    func testA409ModelChangedIsItsOwnOutcome() {
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: nil, thrown: APIError.conflict(code: "model_changed"),
                                                sawDone: false, sawError: false), .modelChanged)
        // Any other conflict stays a server error with its banner.
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: nil, thrown: APIError.conflict(code: nil),
                                                sawDone: false, sawError: false), .serverError(409))
    }

    func testAStopAsTheServerRefusesTheTurnIsNotAStoppedTurn() {
        // Stop pressed in a known thread, then the 409 comes back: the server
        // ran and kept nothing, so there is nothing to re-read.
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let turn = UUID()
        state.turnStarted(turn, threadId: 5, baselineMessageId: 10)
        XCTAssertEqual(state.stop(queue: &queue), .reread(threadId: 5))
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: state.plan(for: turn),
                                                thrown: APIError.conflict(code: "model_changed"),
                                                sawDone: false, sawError: false), .refusedAfterStop)
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: .restoreDraft,
                                                thrown: APIError.conflict(code: "model_changed"),
                                                sawDone: false, sawError: false), .refusedAfterStop)
        XCTAssertTrue(queue.isHalted, "the queue stays paused")
        // Retiring its marker leaves no placeholder for a question never stored.
        state.rereadsFinished(turn: turn)
        XCTAssertTrue(state.markers.isEmpty)
    }

    func testAStopAfterTheServerAcceptedTheTurnStillRereads() {
        // #737: a stop of a turn the server took re-reads, whatever the
        // cancelled request threw, and another 409 doesn't change that.
        let plan = ChatStopState.Plan.reread(threadId: 5)
        for thrown: Error? in [CancellationError(), APIError.network(URLError(.cancelled)),
                               APIError.conflict(code: nil), nil] {
            XCTAssertEqual(ChatTurnOutcome.classify(stopped: plan, thrown: thrown, sawDone: thrown == nil,
                                                    sawError: false), .stopped(plan))
        }
    }

    func testAStopBeforeTheThreadIdPutsTheDraftBack() {
        // Nothing queued: the draft returns to the composer, and a direct send works.
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let stopped = UUID()
        state.turnStarted(stopped, threadId: nil, baselineMessageId: nil)
        XCTAssertEqual(state.stop(queue: &queue), .restoreDraft)
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: state.plan(for: stopped), thrown: CancellationError(),
                                                sawDone: false, sawError: false), .stopped(.restoreDraft))
        XCTAssertEqual(queue.failurePlacement(fromQueue: false, composerIsEmpty: true), .composer)
        XCTAssertFalse(queue.shouldQueueNewMessage(isSending: false, isRecovering: false),
                       "sending the restored draft goes straight out")

        // A follow-up queued during the unwind: the draft goes ahead of it, paused.
        var waiting = ChatSendQueue<String>()
        var other = ChatStopState()
        let turn = UUID()
        other.turnStarted(turn, threadId: nil, baselineMessageId: nil)
        other.stop(queue: &waiting)
        waiting.enqueue("Follow-up")
        _ = other.admit(.threadId(42)) // a header delivered after Stop
        XCTAssertEqual(other.plan(for: turn), .restoreDraft)
        XCTAssertEqual(waiting.failurePlacement(fromQueue: false, composerIsEmpty: true), .queueFront)
        waiting.requeueFront(.init(id: UUID(), payload: "Draft"))
        waiting.halt()
        XCTAssertFalse(waiting.shouldDrain(isSending: false, isRecovering: false, isPreparingImages: false))
        other.turnEnded(turn)
        waiting.resume()
        XCTAssertEqual(waiting.popNext()?.payload, "Draft", "order is kept")
        XCTAssertEqual(waiting.popNext()?.payload, "Follow-up")
        let resent = UUID()
        other.turnStarted(resent, threadId: nil, baselineMessageId: nil)
        XCTAssertNotNil(other.admit(.threadId(43)), "the resent turn's events apply")
        XCTAssertEqual(other.stop(queue: &waiting), .reread(threadId: 43))
    }

    func testAStopWinsOverWhateverTheCancelledRequestThrows() {
        let thrown: [Error] = [
            APIError.unauthorized, APIError.serverError(500), CancellationError(),
            APIError.network(URLError(.cancelled)), URLError(.timedOut), NSError(domain: "x", code: 1),
        ]
        for plan in [ChatStopState.Plan.restoreDraft, .reread(threadId: 7)] {
            for error in thrown {
                XCTAssertEqual(ChatTurnOutcome.classify(stopped: plan, thrown: error, sawDone: false, sawError: false),
                               .stopped(plan), "\(error)")
            }
            XCTAssertEqual(ChatTurnOutcome.classify(stopped: plan, thrown: nil, sawDone: false, sawError: false),
                           .stopped(plan))
        }
    }

    func testOutcomesWithoutAStopAreUnchanged() {
        func outcome(_ error: Error?, done: Bool = false, error sse: Bool = false) -> ChatTurnOutcome {
            ChatTurnOutcome.classify(stopped: nil, thrown: error, sawDone: done, sawError: sse)
        }
        XCTAssertEqual(outcome(nil, done: true), .done)
        XCTAssertEqual(outcome(nil, error: true), .reportedError)
        XCTAssertEqual(outcome(nil), .dropped)
        XCTAssertEqual(outcome(APIError.unauthorized), .unauthorized)
        XCTAssertEqual(outcome(APIError.serverError(429)), .serverError(429))
        XCTAssertEqual(outcome(CancellationError()), .cancelled)
        XCTAssertEqual(outcome(APIError.network(URLError(.networkConnectionLost))), .dropped)
        XCTAssertEqual(outcome(NSError(domain: "x", code: 1)), .failed)
        XCTAssertEqual(outcome(NSError(domain: "x", code: 1), done: true), .settled)
    }

    func testALocallyStoppedTurnKeepsItsPlaceholderThroughTheRereads() {
        // Stopped during a tool read: the server's aborted row is the hidden
        // tool call, so history gains only the question.
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let turn = UUID()
        state.turnStarted(turn, threadId: 7, baselineMessageId: 2)
        XCTAssertEqual(state.stop(queue: &queue), .reread(threadId: 7))
        let before = [message(1, .user), message(2, .assistant)]
        let stored = before + [message(3, .user, "Why?")]

        XCTAssertFalse(state.resolve(turn: turn, history: before), "0 s: not stored yet; the local turn stays")
        XCTAssertTrue(state.resolve(turn: turn, history: stored), "0.5 s: history has the question")
        state.turnEnded(turn)
        state.rereadsFinished(turn: turn)
        for _ in 0..<2 { // the applied re-read, then a later history load
            let placeholders = state.placeholders(in: stored)
            XCTAssertEqual(placeholders, [3])
            let rows = ChatView.historyRows(stored, placeholders: placeholders)
            guard case .persisted(let placeholder)? = rows.last else { return XCTFail("placeholder") }
            XCTAssertEqual(rows.count, 4)
            XCTAssertEqual(placeholder.status, .aborted)
            XCTAssertLessThan(placeholder.id, 0, "never mistaken for a server row")
            XCTAssertEqual(CoachWorkLogView.sentence(for: placeholder.workLog, stopped: true), "Stopped early.")
        }
        // Another turn's unanswered question never gets one.
        let later = stored + [message(4, .user, "And now?")]
        XCTAssertEqual(state.placeholders(in: later), [3])
    }

    func testAnUnmatchedStopNeverLabelsALaterQuestion() {
        // Stopped before the request reached the server: no re-read finds it.
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let stopped = UUID()
        state.turnStarted(stopped, threadId: 7, baselineMessageId: 2)
        state.stop(queue: &queue)
        let history = [message(1, .user), message(2, .assistant)]
        for _ in ChatView.stopRereadDelays { XCTAssertFalse(state.resolve(turn: stopped, history: history)) }
        state.turnEnded(stopped)
        state.rereadsFinished(turn: stopped)
        XCTAssertTrue(state.markers.isEmpty, "retired when its re-reads end without a match")

        // The next question's answer is hidden (a max_tokens reply with tool_use blocks).
        let next = history + [message(3, .user, "Next?")]
        XCTAssertEqual(state.placeholders(in: next), [])
        XCTAssertEqual(ChatView.historyRows(next, placeholders: state.placeholders(in: next)), next.map { .persisted($0) })
    }

    func testAnUnmatchedStopIsRetiredWhenTheNextTurnStarts() {
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let stopped = UUID()
        state.turnStarted(stopped, threadId: 7, baselineMessageId: 2)
        state.stop(queue: &queue)
        state.turnEnded(stopped)
        // A new turn starts while the old re-reads are still pending.
        state.turnStarted(UUID(), threadId: 7, baselineMessageId: 2)
        XCTAssertTrue(state.markers.isEmpty)
        XCTAssertFalse(state.resolve(turn: stopped, history: [message(3, .user)]),
                       "a late re-read cannot claim the new turn's question")
    }

    func testStopRecordsEndWhenTheServerRowIsVisibleAndStayBounded() {
        var state = ChatStopState()
        var queue = ChatSendQueue<String>()
        let turn = UUID()
        state.turnStarted(turn, threadId: 7, baselineMessageId: 2)
        state.stop(queue: &queue)
        let stored = [message(3, .user), message(4, .assistant, "Partial", status: .aborted)]
        XCTAssertTrue(state.resolve(turn: turn, history: stored))
        XCTAssertEqual(state.placeholders(in: stored), [])
        XCTAssertTrue(state.markers.isEmpty, "the aborted row says it now; the record is dropped")
        XCTAssertEqual(ChatView.historyRows(stored), stored.map { .persisted($0) })
        guard case .persisted(let partial) = ChatView.historyRows(stored)[1] else { return XCTFail("partial") }
        XCTAssertEqual(CoachWorkLogView.sentence(for: partial.workLog, stopped: partial.status == .aborted),
                       "Stopped early.")

        for index in 0..<(ChatStopState.markerLimit + 4) {
            let next = UUID()
            state.turnStarted(next, threadId: 100 + index, baselineMessageId: nil)
            state.stop(queue: &queue)
            state.turnEnded(next)
        }
        XCTAssertEqual(state.markers.count, ChatStopState.markerLimit)

        // Two stops that resolve to one question keep one record.
        var twice = ChatStopState()
        for _ in 0..<2 {
            let next = UUID()
            twice.turnStarted(next, threadId: 9, baselineMessageId: 2)
            twice.stop(queue: &queue)
            XCTAssertTrue(twice.resolve(turn: next, history: [message(3, .user)]))
            twice.turnEnded(next)
        }
        XCTAssertEqual(twice.markers.count, 1)
    }

    // MARK: The waiting question

    func testAWaitingQuestionIsInkedLikeASentOne() {
        let id = UUID()
        let persisted = ChatMessage(id: 1, role: .user, content: "Why?", createdAt: .now)
        let waiting = ChatRowStyle.questionInk(.optimistic(id: id, content: "Why?", attachments: []))
        XCTAssertEqual(waiting, ChatRowStyle.questionInk(.sent(id: id, content: "Why?", attachments: [])))
        XCTAssertEqual(waiting, ChatRowStyle.questionInk(.persisted(persisted)))
        XCTAssertEqual(waiting, Theme.Palette.ink)
    }

    // MARK: api_failure

    func testCancelledRequestsAreNotLoggedAsFailures() {
        let path = "/api/threads/1"
        XCTAssertFalse(APIClient.logsTransportFailure(path: path, error: URLError(.cancelled), taskCancelled: false))
        XCTAssertFalse(APIClient.logsTransportFailure(
            path: path, error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled), taskCancelled: false))
        XCTAssertFalse(APIClient.logsTransportFailure(path: path, error: CancellationError(), taskCancelled: false))
        let wrapped = NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.cancelled)])
        XCTAssertFalse(APIClient.logsTransportFailure(path: path, error: wrapped, taskCancelled: false))
        XCTAssertFalse(APIClient.logsTransportFailure(path: path, error: URLError(.timedOut), taskCancelled: true),
                       "a request whose task was cancelled is not a failure")
    }

    func testRealTransportFailuresAreStillLogged() {
        XCTAssertTrue(APIClient.logsTransportFailure(path: "/api/chat", error: URLError(.timedOut), taskCancelled: false))
        XCTAssertTrue(APIClient.logsTransportFailure(
            path: "/api/chat", error: URLError(.notConnectedToInternet), taskCancelled: false))
        XCTAssertFalse(APIClient.logsTransportFailure(
            path: "/api/log/client", error: URLError(.timedOut), taskCancelled: false))
    }
}
