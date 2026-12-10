import SwiftUI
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

    func testAValueEndsOnTheTextEdgeUnlessTheRowHasAnAccessory() {
        // "Version 1.4 (212)" opens nothing, so its value is flush with the row's trailing edge.
        XCTAssertEqual(SettingsRowLayout.valueTrailingInset(.none), 0)
        // Rows that open something end in the accessory; their values share one column.
        XCTAssertEqual(SettingsRowLayout.valueTrailingInset(.chevron), 22)
        XCTAssertEqual(SettingsRowLayout.valueTrailingInset(.external), SettingsRowLayout.valueTrailingInset(.chevron))
        XCTAssertEqual(SettingsRowLayout.Accessory.external.symbol, "arrow.up.right")
        XCTAssertEqual(SettingsRowLayout.Accessory.refresh.symbol, "arrow.clockwise")
        XCTAssertNil(SettingsRowLayout.Accessory.busy.symbol)
        XCTAssertNil(SettingsRowLayout.Accessory.none.symbol)
    }

    func testSegmentsAreAsWideAsTheWidestLabelAndShareANarrowerOffer() {
        XCTAssertEqual(SettingsSegmentedMetrics.segmentWidth(widest: 98, count: 2, offered: nil), 98)
        XCTAssertEqual(SettingsSegmentedMetrics.segmentWidth(widest: 98, count: 2, offered: 400), 98)
        XCTAssertEqual(SettingsSegmentedMetrics.segmentWidth(widest: 98, count: 2, offered: 150), 75)
        XCTAssertEqual(SettingsSegmentedMetrics.segmentWidth(widest: 98, count: 0, offered: 150), 0)
        XCTAssertGreaterThanOrEqual(SettingsSegmentedMetrics.hitHeight, 44)
        // The tap area reaches past the 32 pt track instead of taking room in the row.
        XCTAssertEqual(SettingsSegmentedMetrics.trackHeight + 2 * SettingsSegmentedMetrics.hitOutset,
                       SettingsSegmentedMetrics.hitHeight)
    }

    func testTheLastGroupClearsABottomTabBar() {
        // iPhone's tab bar covers the bottom of the page; iPhone Duo's rail does not.
        XCTAssertEqual(SettingsRowLayout.bottomPadding(inset: 83), 115)
        XCTAssertEqual(SettingsRowLayout.bottomPadding(inset: 0), 32)
        XCTAssertEqual(SettingsRowLayout.bottomPadding(inset: -4), 32)
    }

    func testANameAndItsValueShareALineOnlyWhenBothFitWhole() {
        // "Version" + "1.4 (212)" in a 306 pt row.
        XCTAssertTrue(SettingsRowLayout.fitsInline(title: 62, value: 70, accessory: nil, spacing: 8, width: 306))
        // At an accessibility size the two no longer fit: the value drops under the name.
        XCTAssertFalse(SettingsRowLayout.fitsInline(title: 190, value: 150, accessory: 24, spacing: 8, width: 306))
        // The accessory's slot counts against the line.
        XCTAssertTrue(SettingsRowLayout.fitsInline(title: 100, value: 190, accessory: nil, spacing: 8, width: 300))
        XCTAssertFalse(SettingsRowLayout.fitsInline(title: 100, value: 190, accessory: 14, spacing: 8, width: 300))
        // A row with no value is always one line; its name wraps by words if it must.
        XCTAssertTrue(SettingsRowLayout.fitsInline(title: 400, value: nil, accessory: 14, spacing: 8, width: 300))
    }

    func testDeviceRowsCarryTheirOneActionAndFlagALapsedWhoop() throws {
        let devices = try JSONDecoder().decode(ConnectedDevices.self, from: Data("""
        {"main_device":"whoop","devices":[
          {"id":"whoop","label":"Whoop","connected":true,"can_be_main":true,"is_main":true,"last_data_date":null},
          {"id":"apple_health","label":"Apple Health","connected":false,"can_be_main":true,"is_main":false,"last_data_date":null},
          {"id":"garmin","label":"Garmin","connected":true,"can_be_main":true,"is_main":false,"last_data_date":null}]}
        """.utf8))
        let rows = SettingsFormat.deviceRows(devices, whoop: .connected)
        XCTAssertEqual(rows.map(\.label), ["Whoop", "Apple Health", "Garmin"])
        XCTAssertEqual(rows.map(\.value), ["Main", "Connect", "Connected"])
        // Each row does the one thing its device allows, with no page between.
        XCTAssertEqual(rows.map(\.action), [.whoop, .appleHealth, .garminKey])
        XCTAssertEqual(rows[1].detail, "Reads Health on this iPhone")
        XCTAssertTrue(rows[2].detail.hasSuffix("Tap to replace the key."))
        XCTAssertFalse(rows.contains(where: \.needsAttention))

        // Two connected devices could be the main one, so Settings offers the choice.
        XCTAssertTrue(SettingsFormat.canChooseMainDevice(devices))

        // Once iOS has shown its Health sheet it won't again: the row points
        // at the Health app instead of offering the same Connect.
        let asked = SettingsFormat.deviceRows(devices, whoop: .connected, healthAsked: true)
        XCTAssertEqual(asked[1].action, .healthApp)
        XCTAssertEqual(asked[1].value, "Open Health")
        XCTAssertFalse(SettingsFormat.appleHealthPendingNote.contains("access is set"))

        let lapsed = SettingsFormat.deviceRows(devices, whoop: .needsReconnect)
        XCTAssertEqual(lapsed[0].value, "Reconnect needed")
        XCTAssertTrue(lapsed[0].needsAttention)
        XCTAssertFalse(lapsed[2].needsAttention)
    }

    func testAConnectedAppleHealthRowDoesNothingAndAnUnconnectedGarminAsksForItsKey() throws {
        let devices = try JSONDecoder().decode(ConnectedDevices.self, from: Data("""
        {"main_device":"apple_health","devices":[
          {"id":"apple_health","label":"Apple Health","connected":true,"can_be_main":true,"is_main":true,"last_data_date":null},
          {"id":"garmin","label":"Garmin","connected":false,"can_be_main":true,"is_main":false,"last_data_date":null}]}
        """.utf8))
        let rows = SettingsFormat.deviceRows(devices, whoop: nil)
        XCTAssertEqual(rows.map(\.action), [.none, .garminKey])
        XCTAssertEqual(rows.map(\.value), ["Main", "Connect"])
        XCTAssertFalse(rows[1].detail.contains("replace"))
    }

    func testTheMainDeviceChoiceIsOfferedOnlyWhenThereIsOne() throws {
        func devices(main: String?, garmin: Bool) throws -> ConnectedDevices {
            try JSONDecoder().decode(ConnectedDevices.self, from: Data("""
            {"main_device":\(main.map { "\"\($0)\"" } ?? "null"),"devices":[
              {"id":"whoop","label":"Whoop","connected":true,"can_be_main":true,"is_main":\(main == "whoop"),"last_data_date":null},
              {"id":"garmin","label":"Garmin","connected":\(garmin),"can_be_main":true,"is_main":false,"last_data_date":null}]}
            """.utf8))
        }
        // One device: its own row already says "Main".
        XCTAssertFalse(SettingsFormat.canChooseMainDevice(try devices(main: "whoop", garmin: false)))
        XCTAssertTrue(SettingsFormat.canChooseMainDevice(try devices(main: "whoop", garmin: true)))
        // Connected but never chosen.
        XCTAssertTrue(SettingsFormat.canChooseMainDevice(try devices(main: nil, garmin: false)))
    }

    func testPortraitGroupsFlowDownAndNeverSitOnTheFoldBand() {
        let band: ClosedRange<CGFloat> = 331 ... 401
        // Everything above the band while it fits.
        XCTAssertEqual(FoldFlowColumn.tops(heights: [120, 100], spacing: 28, band: band), [0, 148])
        // A group that would reach the band starts on the lower page, and the
        // next follows it: a taller Devices group pushes Preferences down
        // instead of being drawn under it.
        XCTAssertEqual(FoldFlowColumn.tops(heights: [270, 80, 150], spacing: 28, band: band), [0, 401, 509])
        // The first group never moves, and what follows clears it.
        XCTAssertEqual(FoldFlowColumn.tops(heights: [420, 150], spacing: 28, band: band), [0, 448])
        for heights in [[120.0, 100], [270, 80, 150], [420, 150], [331, 10, 10]] as [[CGFloat]] {
            let tops = FoldFlowColumn.tops(heights: heights, spacing: 28, band: band)
            for index in tops.indices.dropFirst() {
                XCTAssertGreaterThanOrEqual(tops[index], tops[index - 1] + heights[index - 1] + 28)
                let onBand = tops[index] < band.upperBound && tops[index] + heights[index] > band.lowerBound
                XCTAssertFalse(onBand, "group \(index) of \(heights) is drawn on the fold band")
            }
        }
    }

    func testTheModelRowPointsAtTheProviderInAFewWords() {
        XCTAssertNil(SettingsFormat.modelProblem(.ready, provider: .cursor))
        XCTAssertEqual(SettingsFormat.modelProblem(.outOfUsage, provider: .cursor), "Cursor is out of usage")
        XCTAssertEqual(SettingsFormat.modelProblem(.keyRejected, provider: .anthropic), "Anthropic rejected the key")
        // Never the provider row's own sentence, which sits right under it.
        for health in [CoachProviderHealth.outOfUsage, .keyRejected, .reauthorizationRequired, .notConfigured, .unavailable] {
            XCTAssertNotEqual(SettingsFormat.modelProblem(health, provider: .cursor), health.detail(.cursor))
        }
    }

    func testTheMainDeviceNoteMentionsSwitchingOnlyWhenThereIsSomethingToSwitchTo() {
        XCTAssertTrue(DevicesPresentation.mainDeviceNote(canSwitch: true).hasSuffix("Switching keeps your history."))
        XCTAssertFalse(DevicesPresentation.mainDeviceNote(canSwitch: false).contains("Switching"))
    }

    func testOnlyAOneWordRowNameIsKeptOnOneLine() {
        XCTAssertTrue(SettingsRowLayout.isOneWord("Notifications"))
        XCTAssertFalse(SettingsRowLayout.isOneWord("Main device"))
    }

    @MainActor
    func testAOneWordRowNameStaysOnOneLineAtTheLargestTextSize() {
        func height(_ title: String) -> CGFloat {
            let row = SettingsRow(title: title, chevron: true)
                .environment(\.dynamicTypeSize, .accessibility5)
            let host = UIHostingController(rootView: row)
            // A row on the folded pane: 466 pt less the page insets.
            return host.sizeThatFits(in: CGSize(width: 418, height: CGFloat.infinity)).height
        }
        XCTAssertEqual(height("Notifications"), height("Sync"), accuracy: 0.5)
        XCTAssertGreaterThan(height("Remove personal key and sign out"), height("Sync"))
    }

    func testAProviderPageOpensWithTheProblemItsSettingsRowShows() {
        let own = ProviderKeyState(present: true, masked: "sk-ant-…a1b2", fallbackAvailable: false)
        XCTAssertEqual(ProviderKeyWording.title(own), "Your key")
        XCTAssertEqual(ProviderKeyWording.detail(own), "sk-ant-…a1b2")
        XCTAssertEqual(ProviderKeyWording.problem(.keyRejected, provider: .anthropic),
                       ProviderSummary(provider: .anthropic, health: .keyRejected, key: own).detail)
        XCTAssertNil(ProviderKeyWording.problem(.ready, provider: .anthropic))
        XCTAssertNil(ProviderKeyWording.problem(nil, provider: .cursor))
        let shared = ProviderKeyState(present: false, masked: nil, fallbackAvailable: true)
        XCTAssertEqual(ProviderKeyWording.title(shared), "Shared key")
        XCTAssertEqual(ProviderKeyWording.title(ProviderKeyState(present: false, masked: nil, fallbackAvailable: false)), "No key")
    }

    // MARK: Saving a choice

    func testAPickIsShownAtOnceAndSavedOneRequestAtATime() {
        var choice = PendingChoice("mi")
        XCTAssertNil(choice.choose("mi"), "the server already has it")
        XCTAssertEqual(choice.choose("km"), "km")
        XCTAssertEqual(choice.shown, "km")
        XCTAssertEqual(choice.finish(saved: "km"), .settled)
        XCTAssertEqual(choice.confirmed, "km")
    }

    func testQuickTapsEndOnTheLastPickWhateverOrderTheServerAnswers() {
        // Km, then Miles before the first save returns: the second waits.
        var choice = PendingChoice("mi")
        XCTAssertEqual(choice.choose("km"), "km")
        XCTAssertNil(choice.choose("mi"), "a save is running, so nothing else is sent yet")
        XCTAssertEqual(choice.shown, "mi")
        // The first save lands; the server holds km but the person wants miles.
        XCTAssertEqual(choice.finish(saved: "km"), .send("mi"))
        XCTAssertEqual(choice.shown, "mi")
        XCTAssertEqual(choice.finish(saved: "mi"), .settled)
        XCTAssertEqual(choice.confirmed, "mi")
        XCTAssertEqual(choice.shown, "mi")

        // Km, Miles, Km: the middle pick is never sent.
        var burst = PendingChoice("mi")
        XCTAssertEqual(burst.choose("km"), "km")
        XCTAssertNil(burst.choose("mi"))
        XCTAssertNil(burst.choose("km"))
        XCTAssertEqual(burst.finish(saved: "km"), .settled)
        XCTAssertEqual(burst.shown, "km")
    }

    func testAFailedSaveGoesBackToWhatTheServerHasUnlessANewerPickWaits() {
        var choice = PendingChoice("mi")
        XCTAssertEqual(choice.choose("km"), "km")
        XCTAssertEqual(choice.finish(saved: nil), .failed)
        XCTAssertEqual(choice.shown, "mi")

        // The first save fails, but the person has already gone back to miles:
        // the server still has miles, so there is nothing to send or report.
        var changed = PendingChoice("mi")
        XCTAssertEqual(changed.choose("km"), "km")
        XCTAssertNil(changed.choose("mi"))
        XCTAssertEqual(changed.finish(saved: nil), .settled)
        XCTAssertEqual(changed.shown, "mi")
    }

    func testALoadedValueNeverOverwritesAPickBeingSaved() {
        var choice = PendingChoice("mi")
        XCTAssertEqual(choice.choose("km"), "km")
        choice.load("mi")
        XCTAssertEqual(choice.shown, "km")
        XCTAssertEqual(choice.finish(saved: "km"), .settled)
        choice.load("mi")
        XCTAssertEqual(choice.shown, "mi")
        // A locale default is stored once even though it is what is shown.
        XCTAssertEqual(choice.choose("mi", always: true), "mi")
    }

    // MARK: Opening Settings

    func testSettingsIsOneColumnWhereTheWidthCannotHoldTwoPages() {
        // iPhone Duo open: the whole pane beside the rail.
        XCTAssertTrue(SettingsRowLayout.isTwoPage(width: 867, regular: true))
        XCTAssertTrue(SettingsRowLayout.isTwoPage(width: 669, regular: true))
        // Coach's conversation column beside its list.
        XCTAssertFalse(SettingsRowLayout.isTwoPage(width: 372, regular: true))
        XCTAssertFalse(SettingsRowLayout.isTwoPage(width: 867, regular: false))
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
        // At a large text size the label is taller and rises with its own
        // height, and the floor rises with it: text never ends on the label.
        let large = DynamicTypeSize.accessibility3
        let label = LandformShape.chartLabelSize("Best week 41.3 mi", large).height
        XCTAssertGreaterThan(label, LandformShape.Layout.averageLabelRise)
        XCTAssertEqual(LandformShape.Layout.averageLabelRise(large), label + Theme.Spacing.xxs)
        XCTAssertEqual(LandformShape.Layout.textFloor(pane, averageLabel: true, gap: 8, dynamicTypeSize: large),
                       ridge - label - Theme.Spacing.xxs - 8)
        XCTAssertEqual(LandformShape.Layout.averageLabelRise(.large), LandformShape.Layout.averageLabelRise)
        // The window's fade is never shorter than the line it fades, and the
        // gap to the ground's label opens up so the label is not one more line.
        XCTAssertEqual(WholeRows.fade(.large), 20)
        XCTAssertGreaterThan(WholeRows.fade(large), 30)
        XCTAssertEqual(WholeRows.groundGap(.large), 8)
        XCTAssertEqual(WholeRows.groundGap(large), 24)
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
