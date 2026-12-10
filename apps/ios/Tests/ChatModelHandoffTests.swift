import XCTest
@testable import Coach

/// Where a conversation moved to another model, and the short reason an
/// earlier failed turn keeps. Synthetic rows only.
final class ChatModelHandoffTests: XCTestCase {
    private typealias Row = ChatView.ChatRow

    private func question(_ id: Int) -> Row {
        .persisted(ChatMessage(id: id, role: .user, content: "Hey", createdAt: .now))
    }

    private func reply(_ id: Int, _ model: String?, status: ChatMessage.Status = .complete) -> Row {
        .persisted(ChatMessage(id: id, role: .assistant, content: "Hi", createdAt: .now, status: status, model: model))
    }

    func testDecodesTheReplyModelAndToleratesItsAbsence() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stamped = try decoder.decode(ChatMessage.self, from: Data(
            #"{"id":3,"role":"assistant","content":"Hi","created_at":"2026-12-10T20:34:48Z","model":"chatgpt:gpt-6.2-sol"}"#.utf8))
        XCTAssertEqual(stamped.model, "chatgpt:gpt-6.2-sol")
        let older = try decoder.decode(ChatMessage.self, from: Data(
            #"{"id":3,"role":"assistant","content":"Hi","created_at":"2026-12-10T20:34:48Z","model":null}"#.utf8))
        XCTAssertNil(older.model)
    }

    func testMarksTheTurnAnsweredByAnotherModel() {
        // The screenshot's thread: ChatGPT hit its plan limit, then Claude answered.
        let turns: [[Row]] = [
            [question(1), reply(2, "chatgpt:gpt-6.2-sol", status: .error)],
            [question(3), reply(4, "anthropic:claude-sonnet-5-5")],
            [question(5), reply(6, "anthropic:claude-sonnet-5-5")],
        ]
        XCTAssertEqual(ChatModelHandoff.changes(turns, live: nil),
                       [1: .init(from: "chatgpt:gpt-6.2-sol", to: "anthropic:claude-sonnet-5-5")])
    }

    func testRepliesWithNoRecordedModelNeitherStartNorBreakARun() {
        let turns: [[Row]] = [
            [question(1), reply(2, nil)],
            [question(3), reply(4, "anthropic:claude-opus-5-5")],
            [question(5), reply(6, nil)],
            [question(7), reply(8, "anthropic:claude-opus-5-5")],
        ]
        XCTAssertEqual(ChatModelHandoff.changes(turns, live: nil), [:])
    }

    func testTheTurnBeingSentUsesTheModelItWasSentWith() {
        let id = UUID()
        let turns: [[Row]] = [
            [question(1), reply(2, "anthropic:claude-sonnet-5-5")],
            [.optimistic(id: id, content: "Hey", attachments: []), .typing],
        ]
        XCTAssertEqual(ChatModelHandoff.changes(turns, live: "chatgpt:gpt-6.2-sol"),
                       [1: .init(from: "anthropic:claude-sonnet-5-5", to: "chatgpt:gpt-6.2-sol")])
        XCTAssertEqual(ChatModelHandoff.changes(turns, live: "anthropic:claude-sonnet-5-5"), [:])
        // A stored turn never borrows the live model.
        XCTAssertNil(ChatModelHandoff.model(of: [question(1), reply(2, nil)], live: "chatgpt:gpt-6.2-sol"))
    }

    func testNamesAModelTheCatalogNoLongerLists() {
        let listed = CoachModelOption(id: "chatgpt:gpt-6.2-sol", label: "GPT-6.2 Sol", detail: nil, provider: .chatGPT)
        XCTAssertEqual(ChatModelHandoff.option("chatgpt:gpt-6.2-sol", in: [listed]).label, "GPT-6.2 Sol")
        let gone = ChatModelHandoff.option("anthropic:claude-opus-4-8", in: [])
        XCTAssertEqual(gone.provider, .anthropic)
        XCTAssertEqual(ChatModelHandoff.shortName(gone), "Opus 4.8")
        XCTAssertEqual(ChatModelHandoff.option("cursor:composer-2.5-fast", in: []).provider, .cursor)
        XCTAssertEqual(ChatModelHandoff.option("chatgpt:gpt-6.2-sol", in: []).label, "GPT-6.2 Sol")
        XCTAssertEqual(ChatModelHandoff.readable("composer-2.5-fast"), "composer-2.5-fast")
    }

    func testAnEarlierFailureKeepsItsReasonInOneClause() {
        XCTAssertEqual(
            ChatFailedTurnRetry.briefReason("This reply didn't finish. You've reached a ChatGPT plan usage limit. Check Usage in ChatGPT Settings. Send your message again to retry."),
            "You've reached a ChatGPT plan usage limit.")
        XCTAssertEqual(
            ChatFailedTurnRetry.briefReason("This reply didn't finish. Claude couldn't finish this reply. Send your message again to retry."),
            "Claude couldn't finish this reply.")
        XCTAssertNil(ChatFailedTurnRetry.briefReason("This reply didn't finish."))
    }
}
