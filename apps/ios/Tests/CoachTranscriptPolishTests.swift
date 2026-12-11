import SwiftUI
import XCTest
@testable import Coach

/// The Coach transcript polish pass: send errors, failed-turn Retry, work-log
/// lines and narration, chart series, and the thread row's spoken label.
/// Synthetic inputs and canned server bodies only; nothing calls a provider.
final class CoachTranscriptPolishTests: XCTestCase {

    // MARK: Send errors (#4, #12)

    private func payload(_ json: String) -> ChatErrorPayload? {
        ChatErrorPayload.decode(Data(json.utf8))
    }

    func testMissingCursorKeyNamesCursorAndOffersProviderKeys() {
        // The body the route sends when the Cursor provider has no key.
        let body = payload(#"{"error":"No Cursor API key configured. Add a key in Settings or choose another provider.","reason":"missing_key","provider":"cursor"}"#)
        let failure = ChatSendErrors.rejected(status: 503, payload: body)
        XCTAssertEqual(failure.actions, [.providerKeys])
        XCTAssertTrue(failure.message.hasPrefix("Cursor isn’t connected, so your message wasn’t sent."))
        XCTAssertFalse(failure.message.contains("temporarily unavailable"))
        XCTAssertFalse(failure.message.contains("storage"))
    }

    func testMissingKeyFromAnOlderServerUsesTheSelectedProvider() {
        let body = payload(#"{"error":"No Anthropic API key configured.","reason":"missing_key"}"#)
        let failure = ChatSendErrors.rejected(status: 503, payload: body, selected: .anthropic)
        XCTAssertTrue(failure.message.hasPrefix("Anthropic isn’t connected"))
        let unknown = ChatSendErrors.rejected(status: 503, payload: body, selected: nil)
        XCTAssertTrue(unknown.message.hasPrefix("No API key is set up for this model"))
        XCTAssertEqual(unknown.actions, [.providerKeys])
    }

    func testCursorQuotaIsNotBlamedOnAnthropic() {
        let user = ChatSendErrors.streamed(kind: "quota_exceeded", message: "Your Cursor plan is out of usage.",
                                           reason: "quota", origin: "user", provider: "cursor")
        XCTAssertTrue(user.message.hasPrefix("Your Cursor plan is out of usage."))
        XCTAssertFalse(user.message.contains("Anthropic"))
        XCTAssertFalse(user.actions.contains(.retry), "waiting seconds can't fix a used-up plan")

        let shared = ChatSendErrors.rejected(status: 402, payload: payload(#"{"kind":"quota_exceeded","reason":"quota","origin":"env","provider":"cursor"}"#))
        XCTAssertTrue(shared.message.hasPrefix("The shared Cursor plan is out of usage."))
        XCTAssertEqual(shared.actions, [.providerKeys])

        // No body at all: the selected provider still decides the words.
        let bare = ChatSendErrors.rejected(status: 402, payload: nil, selected: .cursor)
        XCTAssertTrue(bare.message.contains("Cursor plan"))
        let anthropic = ChatSendErrors.rejected(status: 402, payload: nil, selected: .anthropic)
        XCTAssertTrue(anthropic.message.hasPrefix("Anthropic credits are used up."))
    }

    func testTransientFailuresKeepRetryAndNameTheProvider() {
        let busy = ChatSendErrors.rejected(status: 429, payload: nil, selected: .cursor)
        XCTAssertEqual(busy.message, "Cursor is busy right now. Wait a moment and try again. Your message is kept.")
        XCTAssertEqual(busy.actions, [.retry])

        let upstream = ChatSendErrors.rejected(status: 502, payload: payload(#"{"kind":"upstream_error","provider":"cursor"}"#))
        XCTAssertTrue(upstream.message.hasPrefix("Cursor returned an error"))
        XCTAssertEqual(upstream.actions, [.retry])

        let timeout = ChatSendErrors.streamed(kind: "upstream_error", message: "The Cursor coach took too long. Try again.",
                                              reason: "timeout", origin: nil, provider: "cursor")
        XCTAssertEqual(timeout.message, "Cursor took too long to answer. Try again. Your message is kept.")
        XCTAssertEqual(timeout.actions, [.retry])

        let storage = ChatSendErrors.rejected(status: 503, payload: payload(#"{"error":"Encrypted attachment storage is unavailable.","code":"attachment_storage_unavailable"}"#))
        XCTAssertTrue(storage.message.hasPrefix("Photos can’t be stored securely right now"))
        XCTAssertEqual(storage.actions, [.retry])

        let down = ChatSendErrors.rejected(status: 503, payload: nil)
        XCTAssertTrue(down.message.hasPrefix("Coach is temporarily unavailable"))
        XCTAssertEqual(down.actions, [.retry])
    }

    func testRejectedKeyAndImageErrorsOfferNoPointlessRetry() {
        let rejected = ChatSendErrors.streamed(kind: "bad_api_key", message: "Your Cursor API key was rejected.",
                                               reason: "invalid_key", origin: "user", provider: "cursor")
        XCTAssertEqual(rejected.message, "Your Cursor key was rejected. Update it in Provider keys, or pick another model below. Your message is kept.")
        XCTAssertEqual(rejected.actions, [.providerKeys])
        XCTAssertEqual(ChatSendErrors.rejected(status: 413, payload: nil).actions, [])
        XCTAssertEqual(ChatSendErrors.rejected(status: 422, payload: payload(#"{"reason":"model_unavailable"}"#)).actions, [])
    }

    func testUnknownStreamedErrorKeepsTheServersSentence() {
        let failure = ChatSendErrors.streamed(kind: "upstream_error", message: "The Cursor coach hit an error. Try again.",
                                              reason: nil, origin: nil, provider: "cursor")
        XCTAssertEqual(failure.message, "The Cursor coach hit an error. Try again. Your message is kept.")
        XCTAssertEqual(failure.actions, [.retry])
    }

    func testOfflineSendSaysNotSentKeptAndUnreachable() {
        let offline = ChatSendErrors.notSent(APIError.network(URLError(.cannotConnectToHost)))
        XCTAssertEqual(offline.message, "Message not sent. Coach can’t reach the server; check your connection. Your message is kept.")
        XCTAssertEqual(offline.actions, [.retry])
        XCTAssertTrue(ChatSendErrors.isUnreachable(URLError(.notConnectedToInternet)))
        let other = ChatSendErrors.notSent(APIError.badResponse)
        XCTAssertTrue(other.message.hasPrefix("Message not sent."))
        XCTAssertEqual(other.actions, [.retry])
    }

    func testRefusedRequestClassifiesWithItsBody() {
        let rejection = ChatRequestRejected(status: 503, payload: payload(#"{"reason":"missing_key","provider":"cursor"}"#))
        XCTAssertEqual(ChatTurnOutcome.classify(stopped: nil, thrown: rejection, sawDone: false, sawError: false),
                       .rejected(rejection))
        XCTAssertNil(ChatErrorPayload.decode(Data("Error: thread not found".utf8)))
    }

    func testStreamedErrorEventCarriesReasonAndProvider() throws {
        let data = Data(#"{"kind":"quota_exceeded","message":"m","origin":"user","reason":"quota","provider":"cursor"}"#.utf8)
        guard case .error(let kind, _, let origin, let reason, let provider, _)? =
                try ChatService.decodeEvent("error", data, JSONDecoder()) else { return XCTFail("not an error event") }
        XCTAssertEqual([kind, origin, reason, provider], ["quota_exceeded", "user", "quota", "cursor"])
        // An older server's event still decodes.
        let old = try ChatService.decodeEvent("error", Data(#"{"kind":"server_error","message":"m"}"#.utf8), JSONDecoder())
        guard case .error(_, _, _, nil, nil, nil)? = old else { return XCTFail("older event") }
    }

    // MARK: Failed-turn Retry (#9)

    private func message(_ id: Int, _ role: ChatMessage.Role, _ content: String, status: ChatMessage.Status = .complete,
                         attachments: [ChatAttachment] = []) -> ChatView.ChatRow {
        .persisted(ChatMessage(id: id, role: role, content: content, createdAt: .distantPast,
                               attachments: attachments, status: status))
    }

    func testRetryResendsTheFailedTurnsOwnQuestionAndPhotos() {
        let photo = ChatAttachment(id: "a1", url: "/api/attachments/a1", mimeType: "image/jpeg", width: 10, height: 10, sizeBytes: 1)
        let rows: [ChatView.ChatRow] = [
            message(1, .user, "Go look at my run"),
            message(2, .assistant, "That was a big effort."),
            message(3, .user, "How was my run just now", attachments: [photo]),
            message(4, .assistant, "This reply didn't finish.", status: .error),
            message(5, .user, "How much faster am I getting"),
            message(6, .assistant, "This reply didn't finish.", status: .error),
        ]
        let first = ChatFailedTurnRetry.question(forFailed: 4, in: rows)
        XCTAssertEqual(first?.content, "How was my run just now")
        XCTAssertEqual(first?.attachments, [photo])
        XCTAssertEqual(ChatFailedTurnRetry.question(forFailed: 6, in: rows)?.content, "How much faster am I getting")
        // Not a failed turn, or no question before it: nothing to resend.
        XCTAssertNil(ChatFailedTurnRetry.question(forFailed: 2, in: rows))
        XCTAssertNil(ChatFailedTurnRetry.question(forFailed: 9, in: [message(9, .assistant, "x", status: .error)]))
    }

    func testRetryIsOneAtATimeAndNeverWhileAReplyRuns() {
        XCTAssertEqual(ChatFailedTurnRetry.state(for: 4, retried: [], retrying: nil, busy: false), .available(enabled: true))
        XCTAssertEqual(ChatFailedTurnRetry.state(for: 4, retried: [], retrying: nil, busy: true), .available(enabled: false))
        XCTAssertEqual(ChatFailedTurnRetry.state(for: 4, retried: [], retrying: 4, busy: true), .retrying)
        XCTAssertEqual(ChatFailedTurnRetry.state(for: 6, retried: [], retrying: 4, busy: false), .available(enabled: false))
        XCTAssertEqual(ChatFailedTurnRetry.state(for: 4, retried: [4], retrying: nil, busy: false), .retried)
    }

    func testFailedNoticeDropsTheResendInstructionOnly() {
        XCTAssertEqual(ChatFailedTurnRetry.displayText("This reply didn't finish. The Coach took too long to answer. Send your message again to retry."),
                       "The Coach took too long to answer.")
        let other = "This reply didn't finish. Gemini 4 Neon (High) ran past the 2-minute limit. Send your question again; a lower reasoning effort usually finishes in time."
        XCTAssertEqual(ChatFailedTurnRetry.displayText(other),
                       "Gemini 4 Neon (High) ran past the 2-minute limit. Send your question again; a lower reasoning effort usually finishes in time.")
        XCTAssertEqual(ChatFailedTurnRetry.displayText("This reply didn't finish."), "This reply didn't finish.")
    }

    // MARK: Composer (#3)

    func testComposerGrowsLessAtAccessibilitySizes() {
        XCTAssertEqual(ChatComposerRules.lineLimit(.large), 1...6)
        XCTAssertEqual(ChatComposerRules.lineLimit(.accessibility3), 1...4)
        XCTAssertGreaterThan(Theme.TypeRole.heroCaption.scaledSize(.accessibility3),
                             Theme.TypeRole.heroCaption.scaledSize(.large))
    }

    // MARK: Work log (#7, #11)

    func testWorkLogLineDropsTheLabelItsUnitAlreadySays() {
        let lines = CoachReadSummary.lines([
            .init(name: "query_workouts", rows: 35, durationMs: 38),
            .init(name: "query_recovery", rows: 30, durationMs: 400),
            .init(name: "query_workouts", rows: nil),
            .init(name: "trigger_whoop_sync", rows: nil, durationMs: 1_500),
        ]).lines
        XCTAssertEqual(lines[0], .init(figure: "35", unit: "workouts", label: nil, note: nil))
        XCTAssertEqual(lines[0].spoken, "35 workouts")
        XCTAssertEqual(lines[1].label, "Recovery")
        XCTAssertEqual(lines[1].spoken, "30 days, Recovery")
        XCTAssertEqual(lines[2].label, "Workouts", "without a count the title is the only name")
        XCTAssertEqual(lines[2].figure, "", "without a count there is no figure, not a dash")
        XCTAssertEqual(lines[3].spoken, "Syncing Whoop")
    }

    func testGluedNarrationFromStoredTurnsIsSeparated() {
        let stored = ["Checking your recent run data now.Loading your workout query tools.Pulling your recent workouts and run splits."]
        XCTAssertEqual(CoachNarration.paragraphs(stored), [
            "Checking your recent run data now.",
            "Loading your workout query tools.",
            "Pulling your recent workouts and run splits.",
        ])
    }

    func testNewTurnsParagraphBreaksAreKept() {
        XCTAssertEqual(CoachNarration.paragraphs(["Checking your readiness.\n\nLoading tools."]),
                       ["Checking your readiness.", "Loading tools."])
    }

    func testNarrationSplitterNeverBreaksNumbersAbbreviationsOrEllipses() {
        let keep = [
            "Your pace was 6.2 km/h and HRV rose 4.5 ms.",
            "Ran in the U.S.Army ten-miler.",
            "Like e.g.The long run.",
            "Waiting...Loading your data.",
            "Waiting…Loading your data.",
            "Read Theme.Palette tokens.",
            "Asked Dr.Smith about it.",
            "Easy pace vs.Tempo runs.",
            "Ready?Let's go.",
            "Check whoop.com for more.",
        ]
        for text in keep {
            XCTAssertEqual(CoachNarration.splitGlued(text), [text], text)
        }
    }

    // MARK: Charts (#10, multi-series)

    private func series(_ id: String, _ label: String, _ unit: String, _ kind: String, _ values: [Double?]) -> ChartBlock.Series {
        ChartBlock.Series(id: id, label: label, unit: unit, kind: kind, values: values)
    }

    /// Message 1666 in thread 194: pace (line) against distance (bars).
    private var paceAndDistance: ChartBlock {
        ChartBlock(fallback: "Pace improved.", title: "Run pace by date (runs ≥2 km)",
                   labels: ["Oct 31", "Nov 7", "Nov 14", "Nov 21", "Nov 28"],
                   series: [series("distance", "Distance", "km", "bar", [5.2, 8.1, 6.0, 10.4, 11.4]),
                            series("pace", "Pace", "min/km", "line", [8.4, 8.2, 7.9, 7.5, 7.9])],
                   references: [], anomalies: [])
    }

    func testEverySeriesGetsARidgeWithTheLineSeriesFirst() {
        let ridges = CoachChartPlan.ridges(paceAndDistance)
        XCTAssertEqual(ridges?.map(\.id), ["pace", "distance"])
    }

    func testTooFewReadingsInAnySeriesFallsBackToTheTable() {
        let block = ChartBlock(fallback: "", title: "t", labels: ["a", "b", "c"],
                               series: [series("a", "A", "", "line", [1, 2, 3]), series("b", "B", "", "bar", [1, nil, nil])],
                               references: [], anomalies: [])
        XCTAssertNil(CoachChartPlan.ridges(block))
        let empty = ChartBlock(fallback: "", title: "t", labels: ["a", "b", "c"],
                               series: [series("a", "A", "", "line", [1, 2, 3]), series("b", "B", "", "bar", [nil, nil, nil])],
                               references: [], anomalies: [])
        XCTAssertEqual(CoachChartPlan.ridges(empty)?.map(\.id), ["a"], "a series with no readings has nothing to lose")
    }

    func testCaptionsCarryTheUnitAndReferencesStayWithTheirSeries() {
        XCTAssertEqual(CoachChartPlan.caption(series("p", "Pace", "min/km", "line", [])), "Pace, min/km")
        XCTAssertEqual(CoachChartPlan.caption(series("s", "WHOOP steps", "steps", "bar", [])), "WHOOP steps")
        let block = ChartBlock(fallback: "", title: "Steps", labels: ["a", "b", "c"],
                               series: [series("s", "WHOOP steps", "steps", "bar", [7000, 9000, 8000]),
                                        series("h", "HRV", "ms", "line", [40, 42, 41])],
                               references: [.init(label: "Prior 30-cycle average", value: 7651, unit: "steps")], anomalies: [])
        XCTAssertEqual(CoachChartPlan.average(block, series: block.series[0], isPrimary: true)?.label, "Prior 30-cycle average, 7,651")
        XCTAssertEqual(CoachChartPlan.average(block, series: block.series[1], isPrimary: false)?.label, "Average, 41")
    }

    func testChartAccessibilityReadsEverySeriesFromTheData() {
        let label = CoachChartPlan.accessibilityLabel(paceAndDistance)
        XCTAssertTrue(label.hasPrefix("Run pace by date (runs ≥2 km)."))
        XCTAssertTrue(label.contains("Distance: 5.2 km on Oct 31 to 11.4 km on Nov 28, low 5.2, high 11.4"))
        XCTAssertTrue(label.contains("Pace: 8.4 min/km on Oct 31 to 7.9 min/km on Nov 28"))
        XCTAssertFalse(label.lowercased().contains("bar chart"))
    }

    // MARK: Thread row (#16)

    func testThreadRowSpeaksTitleDateAndAShortPreview() {
        let report = Array(repeating: "word", count: 3_000).joined(separator: " ")
        let now = Date(timeIntervalSince1970: 1_796_800_000)
        let label = ThreadListLogic.accessibilityLabel(title: "Fitness Data Audit Analysis",
                                                       updatedAt: now.addingTimeInterval(-3_600), preview: report, now: now)
        XCTAssertTrue(label.hasPrefix("Fitness Data Audit Analysis, "))
        XCTAssertTrue(label.hasSuffix("…"))
        XCTAssertLessThan(label.split(separator: " ").count, 40)
        XCTAssertEqual(ThreadListLogic.shortPreview("Short answer."), "Short answer.")
        XCTAssertNil(ThreadListLogic.shortPreview("  "))
    }
}
