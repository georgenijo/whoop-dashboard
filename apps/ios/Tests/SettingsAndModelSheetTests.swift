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

    func testReasoningChipsWrapOnlyWhenTheyPassTheWidth() {
        let chip = CGSize(width: 80, height: 36)
        let oneRow = ChipFlow.rows(sizes: [chip, chip, chip], width: 260, spacing: 8)
        XCTAssertEqual(oneRow.map(\.indices), [[0, 1, 2]])
        XCTAssertEqual(oneRow.first?.width, 256)
        let wrapped = ChipFlow.rows(sizes: [chip, chip, chip], width: 200, spacing: 8)
        XCTAssertEqual(wrapped.map(\.indices), [[0, 1], [2]])
        // A chip wider than the row still gets a row of its own.
        XCTAssertEqual(ChipFlow.rows(sizes: [CGSize(width: 300, height: 36)], width: 200, spacing: 8).map(\.indices), [[0]])
        XCTAssertTrue(ChipFlow.rows(sizes: [], width: 200, spacing: 8).isEmpty)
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
