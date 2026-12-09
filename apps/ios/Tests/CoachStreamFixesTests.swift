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

    private func strip(_ metrics: [(String, String)]) -> CoachPresentationBlock {
        .metricStrip(MetricStrip(fallback: "strip", metrics: metrics.map { label, tone in
            MetricStrip.Metric(label: label, value: 1, displayValue: "1", unit: "", direction: "flat", tone: tone)
        }))
    }

    private func comparison(_ items: [Comparison.Item]) -> CoachPresentationBlock {
        .comparison(Comparison(fallback: "comparison", title: "Today vs 30-day average", items: items))
    }

    func testCoveredStripIsDroppedAndLendsItsTones() {
        let blocks: [CoachPresentationBlock] = [
            strip([("Recovery", "warning"), ("HRV", "positive"), ("RHR", "negative")]),
            comparison([
                item(" recovery ", 47, 63, -16, "%"),
                item("HRV", 40, 38.3, 1.7, "ms", tone: "neutral"),
                item("rhr", 61, 63.3, -2.3, "bpm"),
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
            strip([("Recovery", "warning"), ("Strain", "neutral")]),
            comparison([item("Recovery", 47, 63, -16, "%")]),
        ]
        XCTAssertEqual(CoachPresentationDedup.apply(blocks), blocks)
    }

    func testStripWithoutAComparisonIsUntouched() {
        let blocks: [CoachPresentationBlock] = [strip([("Recovery", "warning")])]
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
        let saved = CoachModelSelectionCache.latest
        CoachModelSelectionCache.latest = .fallback
        defer { CoachModelSelectionCache.latest = saved }
        for dark in [false, true] {
            let disabled = try renderedContrast(CoachModelPicker(disabled: true), dark: dark)
            XCTAssertGreaterThanOrEqual(disabled, 4.5, "disabled model line, \(dark ? "dark" : "light"): \(disabled):1")
            // The measurement is sensitive: the half fade this replaces fails it.
            let faded = try renderedContrast(CoachModelPicker(disabled: true).opacity(0.5), dark: dark)
            XCTAssertLessThan(faded, 4.5, "faded control, \(dark ? "dark" : "light")")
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
        XCTAssertEqual(CoachWorkLogView.sentence(for: reply.workLog), "Stopped early.")
    }

    func testStoppedTurnIsReconciledOnlyOnceHistoryHasTheQuestion() {
        let old = ChatMessage(id: 10, role: .user, content: "Old", createdAt: .now)
        let reply = ChatMessage(id: 11, role: .assistant, content: "Reply", createdAt: .now)
        XCTAssertFalse(ChatRecovery.hasUserMessage([old, reply], afterMessageId: 11))
        let stored = ChatMessage(id: 12, role: .user, content: "Why?", createdAt: .now)
        XCTAssertTrue(ChatRecovery.hasUserMessage([old, reply, stored], afterMessageId: 11))
        XCTAssertTrue(ChatRecovery.hasUserMessage([stored], afterMessageId: nil))
        XCTAssertFalse(ChatRecovery.hasUserMessage([], afterMessageId: nil))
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
