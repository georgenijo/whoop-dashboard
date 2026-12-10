import SwiftUI
import XCTest
@testable import Coach

/// The conversation polish pass: the conversation's name, failed turns that
/// are history, the long-press preview, the composer's controls at large text
/// sizes, "Review with Coach" sending on the tap, and the transcript held
/// while the next one loads. Synthetic inputs only; nothing calls a provider.
final class CoachConversationTests: XCTestCase {

    private func message(_ id: Int, _ role: ChatMessage.Role, _ content: String = "text",
                         status: ChatMessage.Status = .complete) -> ChatView.ChatRow {
        .persisted(ChatMessage(id: id, role: role, content: content, createdAt: Date(timeIntervalSince1970: 0),
                               status: status))
    }

    // MARK: The conversation's name

    func testAConversationShowsItsOwnTitleAndFallsBackToTheOneItOpenedWith() {
        XCTAssertEqual(ChatTitleRules.visible(current: "Long run pacing", initial: "Old name"), "Long run pacing")
        XCTAssertEqual(ChatTitleRules.visible(current: nil, initial: "Easy week plan"), "Easy week plan")
        XCTAssertEqual(ChatTitleRules.visible(current: "  ", initial: " Easy week plan "), "Easy week plan")
    }

    func testTheKeyboardNeverMovesTheNameOffItsPage() {
        // iPhone Duo's cover display: bars on the trailing rail.
        let rail = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 96)
        let railWithKeyboard = EdgeInsets(top: 0, leading: 0, bottom: 320, trailing: 96)
        XCTAssertTrue(ChatLayoutRules.namesItsOwnPage(insets: rail, regularWidth: false))
        XCTAssertTrue(ChatLayoutRules.namesItsOwnPage(insets: railWithKeyboard, regularWidth: false))
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: railWithKeyboard, regularWidth: false),
                       "the composer's rule does read the bottom inset, so it cannot place the name")
        // Unfolded: regular width, keyboard up.
        XCTAssertTrue(ChatLayoutRules.namesItsOwnPage(
            insets: EdgeInsets(top: 0, leading: 0, bottom: 320, trailing: 0), regularWidth: true))
        // A phone names the conversation in its bar, keyboard or not; so does iPad.
        let phone = EdgeInsets(top: 59, leading: 0, bottom: 83, trailing: 0)
        XCTAssertFalse(ChatLayoutRules.namesItsOwnPage(insets: phone, regularWidth: false))
        XCTAssertFalse(ChatLayoutRules.namesItsOwnPage(
            insets: EdgeInsets(top: 59, leading: 0, bottom: 340, trailing: 0), regularWidth: false))
        XCTAssertFalse(ChatLayoutRules.namesItsOwnPage(insets: rail, regularWidth: true, isPad: true))
    }

    func testThePageHeaderKeepsItsLineFromTheFirstQuestion() {
        XCTAssertTrue(ChatTitleRules.pageHeader(namesItsOwnPage: true, title: "Long run pacing", isBlank: false))
        XCTAssertTrue(ChatTitleRules.pageHeader(namesItsOwnPage: true, title: nil, isBlank: false),
                      "the name arriving after the first reply must not move the transcript")
        XCTAssertTrue(ChatTitleRules.pageHeader(namesItsOwnPage: true, title: "Easy week plan", isBlank: true),
                      "a named conversation still loading")
        XCTAssertFalse(ChatTitleRules.pageHeader(namesItsOwnPage: true, title: nil, isBlank: true),
                       "a new blank chat shows nothing")
        XCTAssertFalse(ChatTitleRules.pageHeader(namesItsOwnPage: false, title: "Long run pacing", isBlank: false))
    }

    func testThinkingGivesWayToTheAnswersFirstWords() {
        let asked = [message(1, .user)]
        let streaming = asked + [.typing, .streaming(id: UUID(), content: "Recovery is high")]
        XCTAssertEqual(ChatThinkingCue.withoutIdleWorkRow(streaming, hasTools: false).count, 2)
        XCTAssertEqual(ChatThinkingCue.withoutIdleWorkRow(streaming, hasTools: true).count, 3,
                       "what Coach read stays above the answer")
        XCTAssertEqual(ChatThinkingCue.withoutIdleWorkRow(asked + [.typing], hasTools: false).count, 2,
                       "nothing has arrived, so the line still says so")
    }

    func testANewChatShowsNoTitle() {
        XCTAssertNil(ChatTitleRules.visible(current: nil, initial: nil))
        XCTAssertNil(ChatTitleRules.visible(current: "", initial: " \n"))
    }

    // MARK: Failed turns

    func testOnlyTheLatestFailedTurnKeepsItsRetry() {
        let rows = [
            message(1, .user), message(2, .assistant),
            message(3, .user), message(4, .assistant, status: .error),
            message(5, .user), message(6, .assistant, status: .error),
        ]
        XCTAssertEqual(ChatFailedTurnRetry.latestFailed(in: rows), 6)
        let context = FailedTurnRetryContext(latest: 6)
        XCTAssertTrue(context.isQuiet(4), "an earlier failure is one quiet line")
        XCTAssertFalse(context.isQuiet(6))
    }

    func testAFailedTurnAnsweredLaterIsHistoryWithNothingToRetry() {
        let rows = [
            message(1, .user), message(2, .assistant, status: .error),
            message(3, .user), message(4, .assistant),
        ]
        XCTAssertNil(ChatFailedTurnRetry.latestFailed(in: rows), "Retry would re-ask an old question")
        XCTAssertTrue(FailedTurnRetryContext(latest: nil).isQuiet(2))
        XCTAssertNil(ChatFailedTurnRetry.latestFailed(in: [message(1, .user), message(2, .assistant)]))
    }

    func testAFailedTurnKeepsItsRetryWhileTheNextQuestionIsStillUnanswered() {
        let rows = [
            message(1, .user), message(2, .assistant, status: .error),
            .optimistic(id: UUID(), content: "Again?", attachments: []), .typing,
        ]
        XCTAssertEqual(ChatFailedTurnRetry.latestFailed(in: rows), 2)
    }

    func testAnEarlierFailureBeingSentAgainStillSaysSo() {
        var context = FailedTurnRetryContext(latest: 6)
        context.retrying = 4
        XCTAssertFalse(context.isQuiet(4), "its progress line must stay on screen")
        context.retrying = nil
        context.retried = [4]
        XCTAssertFalse(context.isQuiet(4), "“Sent again below” must stay on screen")
    }

    func testAFailureSentAgainAfterTheConversationMovedOnStillSaysSo() {
        var context = FailedTurnRetryContext(latest: nil)
        context.retried = [2]
        XCTAssertFalse(context.isQuiet(2))
    }

    // MARK: The long-press preview

    func testAShortAnswerIsPreviewedWhole() {
        let excerpt = AnswerExcerpt.opening("  Keep the long run easy.\n")
        XCTAssertEqual(excerpt.text, "Keep the long run easy.")
        XCTAssertFalse(excerpt.isCut)
    }

    func testALongAnswerIsPreviewedByItsOpeningParagraphs() {
        let paragraph = String(repeating: "Keep the first half easy. ", count: 8).trimmingCharacters(in: .whitespaces)
        let answer = Array(repeating: paragraph, count: 6).joined(separator: "\n\n")
        let excerpt = AnswerExcerpt.opening(answer)
        XCTAssertTrue(excerpt.isCut)
        XCTAssertLessThanOrEqual(excerpt.text.count, AnswerExcerpt.limit)
        XCTAssertEqual(excerpt.text, [paragraph, paragraph].joined(separator: "\n\n"), "whole paragraphs only")
    }

    func testOneVeryLongParagraphIsCutAtAWord() {
        let answer = String(repeating: "pacing ", count: 200)
        let excerpt = AnswerExcerpt.opening(answer)
        XCTAssertTrue(excerpt.isCut)
        XCTAssertLessThanOrEqual(excerpt.text.count, AnswerExcerpt.limit)
        XCTAssertTrue(excerpt.text.hasSuffix("pacing"), "never half a word")
    }

    // MARK: The composer's controls at large text sizes

    func testControlsGrowWithTheTextSizeUpToALimit() {
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 1, row: nil), 36)
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 1.25, row: nil), 45)
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 3.1, row: nil), 54, "capped at half again")
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 0.8, row: nil), 36, "never smaller than the default")
    }

    func testControlsBesideTheDraftStayInsideItsRow() {
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 1.35, row: 44), 36)
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 1.35, row: 52), 44)
    }

    func testEveryControlKeepsAFortyFourPointTarget() {
        for scale in [0.8, 1, 1.2, 1.5, 3.1] as [CGFloat] {
            let diameter = ChatComposerRules.controlDiameter(textScale: scale, row: nil)
            let target = ChatComposerRules.controlTarget(diameter: diameter)
            XCTAssertGreaterThanOrEqual(target, 44)
            XCTAssertGreaterThanOrEqual(target, diameter + 8, "the circle never touches its neighbour")
        }
    }

    // MARK: Review with Coach

    func testAReviewRequestIsMarkedToSendAndAPlainDraftIsNot() {
        let review = Notification(name: .coachComposeRequested, object: "Review today.",
                                  userInfo: CoachComposeRequest.sendsOnOpen)
        XCTAssertTrue(CoachComposeRequest.sendsOnOpen(review))
        XCTAssertFalse(CoachComposeRequest.sendsOnOpen(Notification(name: .coachComposeRequested, object: "Draft")))
    }

    func testOnlyTheChatTheReviewOpenedSendsItsQuestion() {
        let id = UUID()
        XCTAssertEqual(ChatOpeningSend.question(requested: id, conversation: id, threadId: nil,
                                                draft: " Review today.\n")?.text, "Review today.")
        XCTAssertNil(ChatOpeningSend.question(requested: id, conversation: UUID(), threadId: nil,
                                              draft: "Review today."), "another new chat")
        XCTAssertNil(ChatOpeningSend.question(requested: nil, conversation: id, threadId: nil,
                                              draft: "Review today."), "a draft nobody asked to send")
    }

    func testAChatThatAlreadyHasAThreadOrNothingToSayNeverSendsOnOpen() {
        let id = UUID()
        XCTAssertNil(ChatOpeningSend.question(requested: id, conversation: id, threadId: 7, draft: "Review today."))
        XCTAssertNil(ChatOpeningSend.question(requested: id, conversation: id, threadId: nil, draft: "  \n"))
        XCTAssertNil(ChatOpeningSend.question(requested: id, conversation: id, threadId: nil, draft: nil))
    }

    func testARequestOnThePageIsNeverAlsoADraftInTheComposer() {
        let opening = ChatOpeningSend.Question(text: "Review today.")
        XCTAssertEqual(ChatOpeningSend.composerDraft("Review today.", threadId: nil, opening: opening), "")
        XCTAssertEqual(ChatOpeningSend.composerDraft("Ask about this run", threadId: nil, opening: nil),
                       "Ask about this run", "a starting point is still a draft")
        XCTAssertEqual(ChatOpeningSend.composerDraft("Review today.", threadId: 7, opening: nil), "",
                       "a chat rebuilt after its first message does not get the draft back")
        XCTAssertEqual(ChatOpeningSend.composerDraft(nil, threadId: nil, opening: nil), "")
    }

    func testTheLastLineRestsCloseToTheComposerButClearOfTheArrowsSlack() {
        XCTAssertGreaterThan(ChatView.endClearance, ChatScrollState.endSlack)
        XCTAssertLessThanOrEqual(ChatView.endClearance, 16, "no band is drawn above the composer to make room for")
    }

    #if DEBUG
    func testTheFixtureReplyStreamsTheAnswerAndThenHistoryHasTheQuestion() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = APIDateDecoding.strategy()
        var streamed = ""
        var finished: String?
        var statuses: [String] = []
        var tools = 0
        var finishedLog: CoachWorkLog?
        for event in FixtureChatReply.events {
            let lines = event.split(separator: "\n").map(String.init)
            let name = try XCTUnwrap(lines.first { $0.hasPrefix("event: ") }).dropFirst("event: ".count)
            let data = try XCTUnwrap(lines.first { $0.hasPrefix("data: ") }).dropFirst("data: ".count)
            switch try ChatService.decodeEvent(String(name), Data(data.utf8), decoder) {
            case .textDelta(let text): streamed += text
            case .status(let text): statuses.append(text)
            case .toolUseStart: tools += 1
            case .toolUseEnd: break
            case .done(let reply, let workLog, _): finished = reply; finishedLog = workLog
            default: XCTFail("unexpected event \(name)")
            }
        }
        XCTAssertEqual(streamed, FixtureChatReply.answer, "status lines are never part of the answer")
        XCTAssertEqual(finished, FixtureChatReply.answer)
        XCTAssertEqual(statuses.count, 4)
        XCTAssertEqual(tools, 3)
        XCTAssertEqual(finishedLog?.tools.count, 3)

        let reply = FixtureChatReply()
        XCTAssertNil(reply.thread, "nothing asked yet")
        reply.ask(Data(#"{"messages":[{"role":"user","content":"Review \"today\"."}],"thread_id":null}"#.utf8))
        let detail = try decoder.decode(ChatThreadDetail.self, from: Data(try XCTUnwrap(reply.thread).utf8))
        XCTAssertEqual(detail.messages.map(\.content), ["Review \"today\".", FixtureChatReply.answer])
        XCTAssertEqual(detail.thread.id, FixtureChatReply.threadId)
    }
    #endif

    // MARK: Holding the previous transcript

    func testASettledTranscriptReadAtItsEndIsHeld() {
        let rows = [message(1, .user), message(2, .assistant)]
        XCTAssertTrue(ChatHandoff.holds(rows, atEnd: true))
        XCTAssertFalse(ChatHandoff.holds(rows, atEnd: false), "held from its end, it would jump")
        XCTAssertFalse(ChatHandoff.holds([], atEnd: true), "a blank chat has nothing to hold")
    }

    func testAReplyStillArrivingIsNeverHeld() {
        let asked = [message(1, .user), message(2, .assistant)]
        XCTAssertFalse(ChatHandoff.holds(asked + [.typing], atEnd: true))
        XCTAssertFalse(ChatHandoff.holds(asked + [.streaming(id: UUID(), content: "Keep")], atEnd: true))
        XCTAssertFalse(ChatHandoff.holds(asked + [.optimistic(id: UUID(), content: "And?", attachments: [])], atEnd: true))
    }

    func testANewTranscriptIsAtRestOnlyOnceItsEndHasStayedOnTheViewportsFoot() {
        var settle = ChatSettle()
        XCTAssertEqual(settle.step(end: nil, viewport: 600), .wait, "nothing measured yet")
        XCTAssertEqual(settle.step(end: 600, viewport: 600), .wait,
                       "the first layout puts the end on the foot before the rows above are measured")
        XCTAssertEqual(settle.step(end: 1_400, viewport: 600), .goToEnd, "estimated rows left it short of its end")
        XCTAssertEqual(settle.step(end: 510, viewport: 600), .goToEnd,
                       "rows shrank: the end is above the foot, canvas under the last line")
        XCTAssertEqual(settle.step(end: 600, viewport: 600), .wait)
        XCTAssertEqual(settle.step(end: 600, viewport: 600), .atRest)
    }

    func testATranscriptShorterThanTheViewportRestsOnceItWillNotMove() {
        var settle = ChatSettle()
        XCTAssertEqual(settle.step(end: 240, viewport: 600), .goToEnd)
        XCTAssertEqual(settle.step(end: 240, viewport: 600), .goToEnd)
        XCTAssertEqual(settle.step(end: 240, viewport: 600), .atRest)
        var moving = ChatSettle()
        XCTAssertEqual(moving.step(end: 240, viewport: 600), .goToEnd)
        XCTAssertEqual(moving.step(end: 240, viewport: 600), .goToEnd)
        XCTAssertEqual(moving.step(end: 300, viewport: 600), .goToEnd, "a move starts the count again")
    }

    func testTheHeldTranscriptIsNeverKeptLongerThanTheLoadingLineWaits() {
        let settle = ChatHandoff.settleChecks * ChatHandoff.frameMilliseconds
        XCTAssertLessThan(settle, ChatLoadingCue.delayMilliseconds)
    }

    @MainActor
    func testTheHandoffOffersTheTranscriptOnScreenOnlyWhileItIsAtItsEnd() {
        let handoff = ChatHandoff()
        let scroll = ChatScrollState()
        let owner = NSObject()
        XCTAssertNil(handoff.held())
        handoff.show([message(1, .user), message(2, .assistant)], title: "Long run pacing", owner: owner, scroll: scroll)
        XCTAssertEqual(handoff.held()?.rows.count, 2)
        XCTAssertEqual(handoff.held()?.title, "Long run pacing", "the name travels with its transcript")
        XCTAssertEqual(handoff.held()?.belongs(to: owner), true)
        XCTAssertEqual(handoff.held()?.belongs(to: NSObject()), false)
        // The reader scrolls up: the end marker is now far below the viewport.
        scroll.viewportHeight = 600
        scroll.update(bottomEdge: 2_000)
        XCTAssertNil(handoff.held())
        // The next conversation takes the screen with nothing drawn yet.
        scroll.update(bottomEdge: 600)
        handoff.show([], title: nil, owner: owner, scroll: scroll)
        XCTAssertNil(handoff.held())
    }

    @MainActor
    func testSigningOutOrLosingTheClientForgetsTheTranscript() {
        let handoff = ChatHandoff()
        let scroll = ChatScrollState()
        var owner: NSObject? = NSObject()
        handoff.show([message(1, .user), message(2, .assistant)], title: nil, owner: owner!, scroll: scroll)
        XCTAssertNotNil(handoff.held())
        owner = nil
        XCTAssertNil(handoff.held(), "a released client's transcript is never offered to the next")
        let next = NSObject()
        handoff.show([message(1, .user), message(2, .assistant)], title: nil, owner: next, scroll: scroll)
        handoff.clear()
        XCTAssertNil(handoff.held())
    }

    // MARK: First frame, header band, keyboard

    func testAConversationsFirstFrameIsLaidOutForWhereTheBarsAre() {
        let rail = EdgeInsets(top: 0, leading: 0, bottom: 43, trailing: 104)
        let folded = ChatChrome.measured(insets: rail, regularWidth: false)
        XCTAssertEqual(folded, ChatChrome(hasSideRail: true, namesItsOwnPage: true))
        let open = ChatChrome.measured(insets: EdgeInsets(), regularWidth: true)
        XCTAssertEqual(open, ChatChrome(hasSideRail: true, namesItsOwnPage: true))
        let phone = ChatChrome.measured(insets: EdgeInsets(top: 59, leading: 0, bottom: 83, trailing: 0), regularWidth: false)
        XCTAssertEqual(phone, ChatChrome(), "a phone has bars along its edges")
        let typing = ChatChrome.measured(insets: EdgeInsets(top: 0, leading: 0, bottom: 320, trailing: 104), regularWidth: false)
        XCTAssertEqual(typing, ChatChrome(hasSideRail: false, namesItsOwnPage: true))
    }

    func testNothingOfTheTranscriptShowsNearTheHeadersName() {
        XCTAssertGreaterThanOrEqual(ChatHeaderRules.below, 12, "canvas runs a line's descent below the name")
        let stops = ChatHeaderRules.fadeStops
        XCTAssertEqual(stops.first?.opacity, 1)
        XCTAssertEqual(stops.last?.opacity, 0)
        XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
        XCTAssertEqual(stops.map(\.opacity), stops.map(\.opacity).sorted(by: >))
        // A third of the way down a resting line is still mostly canvas.
        XCTAssertGreaterThanOrEqual(stops.first { $0.location >= 0.3 }?.opacity ?? 0, 0.6)
        XCTAssertGreaterThanOrEqual(ChatView.transcriptTopUnderHeader, ChatHeaderRules.fade,
                                    "the first line starts clear of the fade")
        XCTAssertLessThan(ChatHeaderRules.largestTextSize, DynamicTypeSize.accessibility3)
    }

    func testHideKeyboardIsOfferedOnlyBesideTheRail() {
        XCTAssertTrue(ChatKeyboardRules.showsHideButton(focused: true, besideRail: true))
        XCTAssertFalse(ChatKeyboardRules.showsHideButton(focused: true, besideRail: false),
                       "a phone's bar keeps its name centred while typing")
        XCTAssertFalse(ChatKeyboardRules.showsHideButton(focused: false, besideRail: true))
    }

    func testThinkingIsTheOnlyRowThatLeavesWithoutAFade() {
        XCTAssertTrue(ChatThinkingCue.isIdleWorkRow(.typing))
        XCTAssertFalse(ChatThinkingCue.isIdleWorkRow(.streaming(id: UUID(), content: "Keep")))
        XCTAssertFalse(ChatThinkingCue.isIdleWorkRow(message(1, .user)))
    }
}
