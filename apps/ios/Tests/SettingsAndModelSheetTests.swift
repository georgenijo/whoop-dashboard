import XCTest
@testable import Coach

/// Settings structure, provider states and the model sheet's wording.
final class SettingsAndModelSheetTests: XCTestCase {
    // MARK: Provider health

    func testProviderHealthPutsARejectedKeyAndAnEmptyPlanAboveAWorkingCatalog() {
        let quota = ProviderTurnFailure(reason: .quota, at: "2026-12-09T15:40:00Z")
        let rejected = ProviderTurnFailure(reason: .invalidKey, at: "2026-12-09T15:40:00Z")
        XCTAssertEqual(CoachProviderHealth(catalog: .ready, failure: nil), .ready)
        XCTAssertEqual(CoachProviderHealth(catalog: .ready, failure: quota), .outOfUsage)
        XCTAssertEqual(CoachProviderHealth(catalog: .ready, failure: rejected), .keyRejected)
        XCTAssertEqual(CoachProviderHealth(catalog: .invalidKey, failure: nil), .keyRejected)
        XCTAssertEqual(CoachProviderHealth(catalog: .invalidKey, failure: quota), .keyRejected)
        XCTAssertEqual(CoachProviderHealth(catalog: .notConfigured, failure: quota), .notConfigured)
        XCTAssertEqual(CoachProviderHealth(catalog: .unavailable, failure: quota), .outOfUsage)
        XCTAssertEqual(CoachProviderHealth(catalog: .unavailable, failure: nil), .unavailable)
    }

    func testEveryBrokenStateNamesItsFixAndOnlyWorkingIsWorking() {
        XCTAssertTrue(CoachProviderHealth.ready.isWorking)
        for health in [CoachProviderHealth.outOfUsage, .keyRejected, .notConfigured, .unavailable] {
            XCTAssertFalse(health.isWorking)
            XCTAssertFalse(health.title.isEmpty)
            XCTAssertFalse(health.detail(.cursor).isEmpty)
        }
        XCTAssertEqual(CoachProviderHealth.keyRejected.keyActionLabel, "Update key")
        XCTAssertEqual(CoachProviderHealth.notConfigured.keyActionLabel, "Add key")
        XCTAssertEqual(CoachProviderHealth.outOfUsage.keyActionLabel, "Change key")
        XCTAssertNil(CoachProviderHealth.ready.keyActionLabel)
        XCTAssertTrue(CoachProviderHealth.outOfUsage.detail(.cursor).contains("out of usage"))
    }

    func testCatalogsDecodeRecentFailureAndTolerateAnOlderServer() throws {
        let cursor = try JSONDecoder().decode(CursorModelCatalogPayload.self, from: Data(
            #"{"status":"ready","models":[],"recent_failure":{"reason":"quota","at":"2026-12-09T15:40:00.000Z"}}"#.utf8))
        XCTAssertEqual(cursor.recentFailure?.reason, .quota)
        let anthropic = try JSONDecoder().decode(AnthropicModelCatalogPayload.self, from: Data(
            #"{"status":"not_configured","models":[],"recent_failure":{"reason":"invalid_key","at":"x"}}"#.utf8))
        XCTAssertEqual(anthropic.recentFailure?.reason, .invalidKey)
        let older = try JSONDecoder().decode(CursorModelCatalogPayload.self, from: Data(
            #"{"status":"ready","models":[]}"#.utf8))
        XCTAssertNil(older.recentFailure)
        let explicitNull = try JSONDecoder().decode(CursorModelCatalogPayload.self, from: Data(
            #"{"status":"ready","models":[],"recent_failure":null}"#.utf8))
        XCTAssertNil(explicitNull.recentFailure)
    }

    func testProviderRowSaysWhoseKeyWhenWorkingAndWhatIsWrongOtherwise() {
        let own = ProviderKeyState(present: true, masked: "sk-ant-…a1b2", fallbackAvailable: false)
        let shared = ProviderKeyState(present: false, masked: nil, fallbackAvailable: true)
        XCTAssertEqual(ProviderSummary(provider: .anthropic, health: .ready, key: own).detail, "Your key sk-ant-…a1b2")
        XCTAssertEqual(ProviderSummary(provider: .cursor, health: .ready, key: shared).detail, "Using the shared key")
        XCTAssertEqual(ProviderSummary(provider: .cursor, health: .outOfUsage, key: own).detail,
                       CoachProviderHealth.outOfUsage.detail(.cursor))
        XCTAssertEqual(ProviderSummary(provider: .anthropic, health: .keyRejected, key: own).detail,
                       CoachProviderHealth.keyRejected.detail(.anthropic))
    }

    // MARK: Settings rows

    func testTrailingValuesShareOneColumnWithOrWithoutAChevron() {
        XCTAssertEqual(SettingsRowLayout.valueTrailingInset(.chevron), SettingsRowLayout.valueTrailingInset(.none))
        XCTAssertEqual(SettingsRowLayout.valueTrailingInset(.menu), SettingsRowLayout.valueTrailingInset(.none))
    }

    // MARK: Model sheet

    func testReasoningTrackPicksTheNearestStopAndClampsAtTheEnds() {
        // Six stops on a 338 pt track: stops sit 63.2 pt apart from x = 11.
        XCTAssertEqual(ReasoningTrack.index(at: 11, width: 338, count: 6), 0)
        XCTAssertEqual(ReasoningTrack.index(at: 327, width: 338, count: 6), 5)
        XCTAssertEqual(ReasoningTrack.index(at: 11 + 63.2 * 3, width: 338, count: 6), 3)
        XCTAssertEqual(ReasoningTrack.index(at: 11 + 63.2 * 2 + 30, width: 338, count: 6), 2)
        XCTAssertEqual(ReasoningTrack.index(at: 11 + 63.2 * 2 + 33, width: 338, count: 6), 3)
        XCTAssertEqual(ReasoningTrack.index(at: -50, width: 338, count: 6), 0)
        XCTAssertEqual(ReasoningTrack.index(at: 900, width: 338, count: 6), 5)
        XCTAssertEqual(ReasoningTrack.index(at: 200, width: 338, count: 1), 0)
        XCTAssertEqual(ReasoningTrack.index(at: 200, width: 338, count: 0), 0)
        XCTAssertEqual(ReasoningTrack.index(at: 300, width: 10, count: 3), 2)
    }

    func testSearchListsEveryMatchAcrossProvidersInProviderOrder() {
        func option(_ id: String, _ label: String, _ provider: CoachModelProvider) -> CoachModelOption {
            CoachModelOption(id: id, label: label, detail: nil, provider: provider)
        }
        let options = [
            option("anthropic:claude-fable-5-2", "Claude Fable 5.2", .anthropic),
            option("anthropic:claude-sonnet-4-6", "Claude Sonnet 4.6", .anthropic),
            option("cursor:gpt-5.6-sol", "GPT-5.6 Sol", .cursor),
            option("chatgpt:gpt-6.2-sol", "GPT-6.2-Sol", .chatGPT),
            option("cursor:composer-2.5", "Composer 2.5", .cursor),
            option("anthropic:claude-sonnet-5-5", "Claude Sonnet 5.5", .anthropic),
        ]
        func ids(_ query: String) -> [String] { CoachModelSheet.searchResults(options, query: query).map(\.id) }
        XCTAssertEqual(ids("SOL"), ["cursor:gpt-5.6-sol", "chatgpt:gpt-6.2-sol"])
        // Older versions are results too; providers in lens order, catalog order within.
        XCTAssertEqual(ids("sonnet"), ["anthropic:claude-sonnet-4-6", "anthropic:claude-sonnet-5-5"])
        XCTAssertEqual(ids("5.5"), ["anthropic:claude-sonnet-5-5"])
        // The id counts as well as the label.
        XCTAssertEqual(ids("composer-2"), ["cursor:composer-2.5"])
        XCTAssertEqual(ids("  fable "), ["anthropic:claude-fable-5-2"])
        XCTAssertTrue(ids("nothing like it").isEmpty)
        XCTAssertEqual(ids("").count, options.count)
        XCTAssertEqual(ids("").first, "anthropic:claude-fable-5-2")
        XCTAssertEqual(ids("").last, "chatgpt:gpt-6.2-sol")
    }

    func testLensStartsOnTheChosenModelsProviderAndOffersChatGPTOnlyWhenListed() {
        XCTAssertEqual(CoachModelSheet.lensProvider(chosen: nil, selected: .cursor, showsChatGPT: false), .cursor)
        XCTAssertEqual(CoachModelSheet.lensProvider(chosen: .anthropic, selected: .cursor, showsChatGPT: false), .anthropic)
        XCTAssertEqual(CoachModelSheet.lensProvider(chosen: .chatGPT, selected: .cursor, showsChatGPT: true), .chatGPT)
        XCTAssertEqual(CoachModelSheet.lensProvider(chosen: .chatGPT, selected: .cursor, showsChatGPT: false), .cursor)
    }

    func testSheetStatusSaysWhatItIsDoingAndNothingWhenIdle() {
        XCTAssertNil(CoachModelSheet.status(isSaving: false, isLoading: false, hasLoaded: true))
        XCTAssertEqual(CoachModelSheet.status(isSaving: false, isLoading: true, hasLoaded: false), "Loading models…")
        XCTAssertEqual(CoachModelSheet.status(isSaving: false, isLoading: true, hasLoaded: true), "Checking providers…")
        XCTAssertEqual(CoachModelSheet.status(isSaving: true, isLoading: true, hasLoaded: true), "Saving…")
    }

    func testModelLineNamesTheReasoningOnce() throws {
        let catalog = try JSONDecoder().decode(CursorModelCatalogPayload.self, from: Data("""
        {"status":"ready","models":[
          {"id":"gemini-4-neon","display_name":"Gemini 4 Neon","description":null,
           "parameters":[{"id":"reasoning","display_name":"Reasoning","values":[
             {"value":"low","display_name":"Low"},{"value":"high","display_name":"High"}]}],
           "variants":[{"params":[{"id":"reasoning","value":"high"}],"display_name":"Gemini 4 Neon","description":null,"is_default":true}]},
          {"id":"gpt-5.5","display_name":"GPT-5.5","description":null,
           "parameters":[{"id":"thinking","display_name":"Thinking","values":[{"value":"true"},{"value":"false"}]}],
           "variants":[{"params":[{"id":"thinking","value":"true"}],"display_name":"GPT-5.5","description":null,"is_default":true}]}
        ]}
        """.utf8))
        var selection = CoachModelSelection.fallback
        selection.cursorStatus = .ready
        selection.cursorModels = catalog.models
        selection.modelPref = "cursor:gemini-4-neon"
        XCTAssertEqual(CoachModelWording.line(selection), "Gemini 4 Neon, high reasoning")
        XCTAssertEqual(CoachModelWording.detail(selection), "High reasoning, Cursor")

        selection.modelPref = "cursor:gpt-5.5"
        let phrase = try XCTUnwrap(CoachModelWording.phrase(selection))
        XCTAssertEqual(phrase, "Reasoning on")
        XCTAssertFalse(CoachModelWording.line(selection).lowercased().contains("reasoning reasoning"))
        XCTAssertFalse(CoachModelWording.line(selection).lowercased().contains("on reasoning"))
    }

    func testSelectedProviderHealthComesFromItsCatalogAndLastTurn() {
        var selection = CoachModelSelection.fallback
        selection.cursorStatus = .ready
        selection.cursorFailure = ProviderTurnFailure(reason: .quota, at: "x")
        selection.anthropicStatus = .invalidKey
        XCTAssertEqual(selection.health(.cursor), .outOfUsage)
        XCTAssertEqual(selection.health(.anthropic), .keyRejected)
    }

    // MARK: Folded layout

    func testTextStopsAboveTheAverageLabelWhenTheLandformHasOne() {
        let pane = PaneGeometry(pose: .folded, size: CGSize(width: 390, height: 800), band: nil,
                                leftPage: 20 ... 370, rightPage: nil)
        let ridge = LandformShape.Layout.ridgeTop(pane)
        XCTAssertEqual(LandformShape.Layout.textFloor(pane, averageLabel: false, gap: 8), ridge - 8)
        XCTAssertEqual(LandformShape.Layout.textFloor(pane, averageLabel: true, gap: 8),
                       ridge - LandformShape.Layout.averageLabelRise - 8)
        XCTAssertLessThan(LandformShape.Layout.textFloor(pane, averageLabel: true, gap: 8), ridge)
    }

    // MARK: Conversation scroll

    func testTranscriptEndingAboveTheViewportIsCorrectedOncePerExcursion() {
        XCTAssertTrue(ChatScrollState.isPastEnd(bottomEdge: -40))
        XCTAssertFalse(ChatScrollState.isPastEnd(bottomEdge: 0))
        XCTAssertFalse(ChatScrollState.isPastEnd(bottomEdge: 600))

        let state = ChatScrollState()
        var corrections = 0
        state.onPastEnd = { corrections += 1 }
        state.viewportHeight = 500
        state.update(bottomEdge: 480)
        XCTAssertEqual(corrections, 0)
        state.update(bottomEdge: -200)
        state.update(bottomEdge: -180)
        XCTAssertEqual(corrections, 1, "One correction while the end stays above the viewport")
        state.update(bottomEdge: 490)
        state.update(bottomEdge: -50)
        XCTAssertEqual(corrections, 2, "A new excursion is corrected again")
    }

    func testAReaderAtTheEndStaysThereWhileAFoldRewrapsRows() {
        let state = ChatScrollState()
        var clock = Date(timeIntervalSince1970: 0)
        state.now = { clock }
        var holds = 0
        state.onHoldBottom = { holds += 1 }
        state.viewportHeight = 500
        state.update(bottomEdge: 480)
        XCTAssertTrue(state.holdBottomIfPinned(for: 1))
        state.update(bottomEdge: 1400)
        XCTAssertEqual(holds, 1)
        XCTAssertTrue(state.isAtBottom, "No jump-to-latest control for a relayout")
        clock = clock.addingTimeInterval(2)
        state.update(bottomEdge: 1400)
        XCTAssertEqual(holds, 1, "After the window a scroll is the reader's own")
        XCTAssertFalse(state.isAtBottom)
        XCTAssertFalse(state.holdBottomIfPinned(), "A reader of older messages is left alone")
    }

    func testKeyboardOrALongerDraftKeepsAReaderAtTheEnd() {
        let state = ChatScrollState()
        let clock = Date(timeIntervalSince1970: 0)
        state.now = { clock }
        var holds = 0
        state.onHoldBottom = { holds += 1 }
        state.viewportHeight = 700
        state.update(bottomEdge: 690)
        state.viewportHeight = 380
        XCTAssertEqual(holds, 1)
        XCTAssertTrue(state.isAtBottom)

        let reading = ChatScrollState()
        reading.now = { clock }
        var readingHolds = 0
        reading.onHoldBottom = { readingHolds += 1 }
        reading.viewportHeight = 700
        reading.update(bottomEdge: 2400)
        reading.viewportHeight = 380
        XCTAssertEqual(readingHolds, 0, "Someone reading older messages is not moved")
    }

    func testDraggingDuringAHoldLetsTheReaderGo() {
        let state = ChatScrollState()
        let clock = Date(timeIntervalSince1970: 0)
        state.now = { clock }
        var holds = 0
        state.onHoldBottom = { holds += 1 }
        state.viewportHeight = 500
        state.update(bottomEdge: 480)
        XCTAssertTrue(state.holdBottomIfPinned(for: 1.2))
        // The keyboard shrinks the viewport, then the reader drags up into
        // history while the hold is still open.
        state.viewportHeight = 300
        let holdsBeforeDrag = holds
        state.userBeganScrolling()
        XCTAssertFalse(state.isHoldingBottom, "pending settle jumps check this and stop")
        state.update(bottomEdge: 1400)
        XCTAssertEqual(holds, holdsBeforeDrag, "no jump back to the end")
        XCTAssertFalse(state.isAtBottom, "the jump-to-latest control can appear")
    }

    func testLoadingCueWaitsLongEnoughNotToFlashOnAQuickLoad() {
        XCTAssertGreaterThanOrEqual(ChatLoadingCue.delayMilliseconds, 300)
        XCTAssertLessThanOrEqual(ChatLoadingCue.delayMilliseconds, 1000)
    }
}
