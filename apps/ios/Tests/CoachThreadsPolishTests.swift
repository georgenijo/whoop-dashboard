import SwiftUI
import XCTest
@testable import Coach

/// The Coach thread list, its drawer and the model sheet: the rules behind
/// renaming, fetching ahead, the fold as the sidebar's edge and a sheet sized to what
/// it holds.
final class CoachThreadsPolishTests: XCTestCase {
    // MARK: Sidebar beside the fold

    func testADragThatStartsOnTheFoldNeverReachesTheRows() {
        let strip = DrawerEdgeRules.sidebarStrip(edge: 495, hinge: 455 ... 495)
        XCTAssertEqual(strip, 443 ... 507, "an edge resting on the fold takes the whole band")
        XCTAssertTrue(strip.contains(475), "the crease itself")
        XCTAssertTrue(strip.contains(444), "the gap between a row's end and the fold")
        XCTAssertFalse(strip.contains(431), "a row's text keeps its swipe")
        XCTAssertFalse(strip.contains(519), "the conversation's text starts clear of it")
        XCTAssertEqual(DrawerEdgeRules.sidebarStrip(edge: 360, hinge: 455 ... 495), 348 ... 372,
                       "an edge dragged off the fold is its own handle")
        XCTAssertEqual(DrawerEdgeRules.sidebarStrip(edge: 360, hinge: nil), 348 ... 372)
    }

    func testTheHairlineIsDroppedOnlyWhileTheEdgeRestsOnTheFold() throws {
        let duo = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 867, hinge: 455 ... 495))
        XCTAssertTrue(duo.restsOnFold(495), "the crease is the divider")
        XCTAssertFalse(duo.restsOnFold(360), "a sidebar dragged narrower needs its own edge")
        let pad = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 1_024, hinge: nil))
        XCTAssertFalse(pad.restsOnFold(pad.defaultWidth))
    }

    func testTheListStopsShortOfTheFoldSoSwipeActionsEndWithTheRow() {
        let edges = ThreadListEdges.resolve(pose: .landscape, width: 495, hinge: 455 ... 495)
        XCTAssertEqual(edges.fold, 40, "the scrolling list ends where the fold band starts")
        XCTAssertEqual(edges.rowTrailing, 24, "inside it a row keeps the plain text inset")
        XCTAssertEqual(edges.top, 28, "the search field starts where a page's title does")
        let drawer = ThreadListEdges.resolve(pose: nil, width: 330, hinge: nil)
        XCTAssertEqual(drawer.fold, 0)
        XCTAssertEqual(drawer.rowTrailing, 24)
        XCTAssertEqual(drawer.top, 12)
    }

    func testTheFootRowSitsOnTheComposersCentreLineBesideTheRail() {
        // The composer's 50 pt glass ends 32 pt above the pane's bottom
        // unfolded and 24 pt folded; a 48 pt row centred on it ends 1 pt higher.
        XCTAssertEqual(ThreadListEdges.footBottom(besideRail: true, folded: false, rowHeight: 48, bottomInset: 0), 33)
        XCTAssertEqual(ThreadListEdges.footBottom(besideRail: true, folded: true, rowHeight: 48, bottomInset: 0), 25)
        XCTAssertEqual(ThreadListEdges.footBottom(besideRail: true, folded: false, rowHeight: 48, bottomInset: 320), 8,
                       "above a keyboard it is the plain gap")
        XCTAssertEqual(ThreadListEdges.footBottom(besideRail: false, folded: true, rowHeight: 48, bottomInset: 34), 8,
                       "above a home indicator")
    }

    func testALiftedRowIsAsWideAsItsHighlight() {
        let drawer = ThreadListEdges.resolve(pose: nil, width: 330, hinge: nil)
        XCTAssertEqual(drawer.liftWidth(listWidth: 330), 306, "12 pt short of the drawer's edge on each side")
        let sidebar = ThreadListEdges.resolve(pose: .landscape, width: 495, hinge: 455 ... 495)
        XCTAssertLessThanOrEqual(sidebar.leading - 12 + sidebar.liftWidth(listWidth: 495), 455,
                                 "ends before the fold band")
    }

    func testTheHiddenTabBarKeepsItsRoomUnderThePage() {
        XCTAssertEqual(DrawerEdgeRules.tabBarReserve(hidden: true, shown: 83, current: 34), 49)
        XCTAssertEqual(DrawerEdgeRules.tabBarReserve(hidden: false, shown: 83, current: 83), 0)
        XCTAssertEqual(DrawerEdgeRules.tabBarReserve(hidden: true, shown: 83, current: 83), 0,
                       "before the bar has gone")
        XCTAssertEqual(DrawerEdgeRules.tabBarReserve(hidden: true, shown: 83, current: 336), 0, "under a keyboard")
        XCTAssertFalse(DrawerEdgeRules.tabBarIsBack(shown: 83, current: 34), "asked for, not yet there")
        XCTAssertTrue(DrawerEdgeRules.tabBarIsBack(shown: 83, current: 83))
    }

    // MARK: Drawer

    @MainActor
    func testTheDrawerStaysBuiltAndTheTabBarStaysAwayUntilThePageIsHome() {
        let drawer = CoachDrawerModel()
        // A slide that has not ended yet: its end is the test's to call.
        drawer.slide = { _, change, _ in change() }
        XCTAssertFalse(drawer.isMounted)
        XCTAssertFalse(drawer.holdsPage)

        drawer.toggle(width: 330)
        XCTAssertTrue(drawer.isMounted)
        XCTAssertTrue(drawer.holdsPage)

        // A thread was picked: the page starts back, and until the slide
        // ends the list is still there to be wiped away and the tab bar
        // stays off the drawer.
        drawer.close()
        XCTAssertFalse(drawer.isOpen)
        XCTAssertTrue(drawer.isMounted, "the list is not emptied part way through the slide")
        XCTAssertTrue(drawer.holdsPage, "the tab bar does not land on the drawer mid-slide")

        drawer.settled()
        XCTAssertFalse(drawer.isMounted)
        XCTAssertFalse(drawer.holdsPage)
    }

    @MainActor
    func testADrawerCaughtOrReopenedMidSlideIsLeftBuilt() {
        let drawer = CoachDrawerModel()
        drawer.slide = { _, change, _ in change() }
        drawer.toggle(width: 330)
        drawer.close()
        // Reopened before the slide ended: the earlier slide's end must not
        // put the list away.
        drawer.toggle(width: 330)
        drawer.settled()
        XCTAssertTrue(drawer.isMounted)
        XCTAssertTrue(drawer.holdsPage)

        // A finger holding the page part way: not settled either.
        drawer.drag(translation: -200, width: 330)
        drawer.settled()
        XCTAssertTrue(drawer.isMounted)

        // An edge drag mounts the list before anything has settled open,
        // and leaves the tab bar alone until it does.
        let fresh = CoachDrawerModel()
        fresh.drag(translation: 40, width: 330)
        XCTAssertTrue(fresh.isMounted)
        XCTAssertFalse(fresh.holdsPage)
        fresh.endDrag(velocity: 0, width: 330)
        XCTAssertFalse(fresh.isMounted, "let go short of half way, it closes and, the slide over, is put away")

        drawer.reset()
        XCTAssertFalse(drawer.isMounted)
        XCTAssertFalse(drawer.holdsPage)
    }

    // MARK: Rename

    func testATypedTitleIsTrimmedAndOnlySavedWhenItChangesSomething() {
        XCTAssertEqual(ThreadListLogic.renamedTitle("  Marathon   block \n", current: "Easy week"), "Marathon block")
        XCTAssertNil(ThreadListLogic.renamedTitle("", current: "Easy week"))
        XCTAssertNil(ThreadListLogic.renamedTitle("   ", current: "Easy week"))
        XCTAssertNil(ThreadListLogic.renamedTitle(" Easy  week ", current: "Easy week"), "the title it already has")
        XCTAssertNotNil(ThreadListLogic.renamedTitle(String(repeating: "x", count: 120), current: "Easy week"))
        XCTAssertNil(ThreadListLogic.renamedTitle(String(repeating: "x", count: 121), current: "Easy week"),
                     "the server's limit")
    }

    func testARetitledThreadKeepsItsPlaceInTheList() {
        let updated = Date(timeIntervalSince1970: 1_700_000_000)
        let thread = ChatThread(id: 7, title: "Old", updatedAt: updated, messageCount: 4, lastPreview: "Hello")
        let renamed = thread.retitled("New")
        XCTAssertEqual(renamed.displayTitle, "New")
        XCTAssertEqual(renamed.id, 7)
        XCTAssertEqual(renamed.updatedAt, updated, "a rename is not activity: the row does not move")
        XCTAssertEqual(renamed.messageCount, 4)
        XCTAssertEqual(renamed.lastPreview, "Hello")
    }

    func testTheCacheGivesAnOpenedConversationItsNewTitle() {
        let cache = ChatTranscriptCache()
        cache.store(Self.detail(1), for: 1)
        cache.store(Self.detail(2), for: 2)
        cache.rename(1, to: "Renamed")
        cache.rename(99, to: "Nobody")
        XCTAssertEqual(cache.transcript(for: 1)?.thread.title, "Renamed")
        XCTAssertEqual(cache.transcript(for: 1)?.messages.first?.content, "Question 1", "the transcript is untouched")
        XCTAssertEqual(cache.transcript(for: 2)?.thread.title, "Thread 2")
        XCTAssertFalse(cache.contains(99))
    }

    func testRenameSendsAPatchAndReturnsTheTitleAsSaved() async throws {
        let api = Self.api()
        ThreadStubProtocol.reset()
        let saved = try await ChatService(api: api).renameThread(id: 42, title: "  Marathon block ")
        XCTAssertEqual(saved, "Marathon block", "the server's trimmed title is what the list shows")
        let request = try XCTUnwrap(ThreadStubProtocol.requests.first)
        XCTAssertEqual(request.method, "PATCH")
        XCTAssertEqual(request.path, "/api/threads/42")
        XCTAssertEqual(request.body, #"{"title":"  Marathon block "}"#)
    }

    func testTheFixtureServerRemembersARenameInTheListAndTheThread() throws {
        defer { UIFixtures.threadTitles.removeAll() }
        let saved = try XCTUnwrap(UIFixtures.rename(path: "/api/threads/2", body: Data(#"{"title":"Sleep debt"}"#.utf8)))
        XCTAssertTrue(saved.contains(#""title":"Sleep debt""#))
        XCTAssertNil(UIFixtures.rename(path: "/api/threads", body: Data(#"{"title":"x"}"#.utf8)))
        XCTAssertNil(UIFixtures.rename(path: "/api/threads/2", body: Data("{}".utf8)))

        let list = #"[{"id":1,"title":"Easy week"},{"id":2,"title":"Sleep and recovery"}]"#
        let renamedList = try XCTUnwrap(UIFixtures.renamed(list, path: "/api/threads"))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(renamedList.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["title"] as? String }, ["Easy week", "Sleep debt"])

        let detail = #"{"thread":{"id":2,"title":"Sleep and recovery"},"messages":[]}"#
        let renamedDetail = try XCTUnwrap(UIFixtures.renamed(detail, path: "/api/threads/2"))
        XCTAssertTrue(renamedDetail.contains("Sleep debt"))
        XCTAssertEqual(UIFixtures.renamed(#"{"plans":[]}"#, path: "/api/plans"), #"{"plans":[]}"#, "other routes are untouched")
    }

    // MARK: Fetching ahead

    func testSomethingFetchedOnAGuessNeverPushesOutSomethingUsed() {
        var cache = RecentCache<Int, String>(capacity: 3)
        cache.insert("a", for: 1)
        cache.insert("b", for: 2)
        cache.insertIfRoom("guess", for: 9)
        XCTAssertEqual(cache.order, [9, 1, 2], "it is the first to go")
        cache.insertIfRoom("another", for: 8)
        XCTAssertFalse(cache.contains(8), "no room: nothing used is dropped for it")
        cache.insertIfRoom("again", for: 1)
        XCTAssertEqual(cache.peek(1), "a", "a key already held is left as it is")
        cache.insert("c", for: 3)
        XCTAssertFalse(cache.contains(9), "and the guess goes before anything used")
        XCTAssertEqual(cache.order, [1, 2, 3])

        cache.update("b2", for: 2)
        cache.update("zz", for: 77)
        XCTAssertEqual(cache.peek(2), "b2")
        XCTAssertEqual(cache.order, [1, 2, 3], "an update is not a use")
        XCTAssertFalse(cache.contains(77))
    }

    func testTheNewestFewAreFetchedAheadOfAFirstOpen() {
        func thread(_ id: Int, daysAgo: Double) -> ChatThread {
            ChatThread(id: id, title: nil, updatedAt: Date(timeIntervalSince1970: 1_700_000_000 - daysAgo * 86_400),
                       messageCount: 2, lastPreview: nil)
        }
        let threads = [thread(1, daysAgo: 9), thread(2, daysAgo: 1), thread(3, daysAgo: 30), thread(4, daysAgo: 0), thread(5, daysAgo: 3)]
        XCTAssertEqual(ChatTranscriptCache.newest(threads), [4, 2, 5])
    }

    func testAPickedConversationWaitsForItsTranscriptAndSharesOneFetch() async throws {
        let api = Self.api()
        ThreadStubProtocol.reset()
        let cache = ChatTranscriptCache()
        // The finger lands, then the tap completes: one request, not two.
        cache.warm(5, api: api)
        let detail = await cache.transcript(for: 5, api: api, within: .seconds(5))
        XCTAssertEqual(detail?.thread.id, 5)
        XCTAssertTrue(cache.contains(5), "what is about to be shown is kept")
        XCTAssertEqual(ThreadStubProtocol.requests.filter { $0.path == "/api/threads/5" }.count, 1)

        // Already in memory: no request at all.
        _ = await cache.transcript(for: 5, api: api, within: .seconds(5))
        cache.warm(5, api: api)
        XCTAssertEqual(ThreadStubProtocol.requests.filter { $0.path == "/api/threads/5" }.count, 1)
    }

    func testASlowTranscriptIsNotWaitedForButIsKeptWhenItLands() async throws {
        let api = Self.api()
        ThreadStubProtocol.reset(delay: 0.4)
        let cache = ChatTranscriptCache()
        let started = ContinuousClock.now
        let detail = await cache.transcript(for: 6, api: api, within: .milliseconds(60))
        XCTAssertNil(detail, "the conversation opens without it")
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(350), "and does not wait for the fetch")
        // The fetch carries on, so the next open has it.
        let later = await cache.transcript(for: 6, api: api, within: .seconds(5))
        XCTAssertEqual(later?.thread.id, 6)
        XCTAssertEqual(ThreadStubProtocol.requests.filter { $0.path == "/api/threads/6" }.count, 1)
    }

    func testRowsAreFetchedAheadAFewAtATimeInOrder() {
        XCTAssertEqual(ChatTranscriptCache.batches([1, 2, 3, 4, 5, 6, 7], width: 3), [[1, 2, 3], [4, 5, 6], [7]])
        XCTAssertEqual(ChatTranscriptCache.batches([], width: 3), [])
        XCTAssertEqual(ChatTranscriptCache.batches([1, 2], width: 0), [])
        XCTAssertEqual(ChatTranscriptCache.prefetchWidth, 3)
    }

    func testOnlyAPickOverTheDrawersKeyboardWaitsForIt() {
        XCTAssertTrue(CoachArrival.waitsForKeyboard(drawerOpen: true, keyboardUp: true))
        XCTAssertFalse(CoachArrival.waitsForKeyboard(drawerOpen: true, keyboardUp: false))
        XCTAssertFalse(CoachArrival.waitsForKeyboard(drawerOpen: false, keyboardUp: true),
                       "beside a sidebar the conversation has its own room and is not behind a drawer")
        XCTAssertLessThanOrEqual(CoachArrival.keyboardLimit, .milliseconds(600), "a keyboard that never reports is not waited on")
    }

    func testATapIsAnsweredWellBeforeTheTranscriptIsGivenUpOn() {
        XCTAssertLessThanOrEqual(ChatTranscriptCache.holdLimit, .milliseconds(120), "an unanswered tap is felt past this")
        XCTAssertGreaterThan(ChatTranscriptCache.arrivalLimit, ChatTranscriptCache.holdLimit)
    }

    func testRowsInViewAreFetchedAndAFailureIsNotAnError() async throws {
        let api = Self.api()
        ThreadStubProtocol.reset(failing: [8])
        let cache = ChatTranscriptCache()
        cache.store(Self.detail(7), for: 7)
        await cache.prefetch([7, 8, 9], api: api)
        XCTAssertEqual(ThreadStubProtocol.requests.map(\.path).sorted(), ["/api/threads/8", "/api/threads/9"],
                       "a cached conversation is not fetched again")
        XCTAssertFalse(cache.contains(8), "it loads itself when it is opened")
        XCTAssertTrue(cache.contains(9))
        XCTAssertEqual(cache.transcript(for: 7)?.thread.title, "Thread 7")
    }

    func testEmptyingTheCacheDropsFetchesBegunForTheLastAccount() async throws {
        let api = Self.api()
        ThreadStubProtocol.reset(delay: 0.15)
        let cache = ChatTranscriptCache()
        cache.warm(4, api: api)
        cache.removeAll()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(cache.contains(4), "a transcript fetched for one account never lands in the next one's cache")
    }

    // MARK: Model sheet

    func testReasoningIsAlwaysCalledReasoningAndItsCaptionNamesTheModel() {
        XCTAssertEqual(CoachModelSheet.reasoningCaption(model: "Gemini 4 Neon", note: "Thorough"),
                       "Thorough. Applies to Gemini 4 Neon.")
        XCTAssertEqual(CoachModelSheet.reasoningCaption(model: "Claude Fable 5.2", note: nil),
                       "Applies to Claude Fable 5.2.")
        XCTAssertEqual(CoachModelSheet.reasoningCaption(model: "GPT-5.5", note: ""), "Applies to GPT-5.5.")
    }

    func testTheSheetIsAsTallAsWhatItHolds() {
        var fit = CoachModelSheetLayout.Fit()
        XCTAssertNil(fit.height, "nothing measured yet")
        XCTAssertEqual(CoachModelSheetLayout.detents(fit: fit, searchable: false),
                       [.height(CoachModelSheetLayout.estimate)])

        // One column: the bar, the models, and reasoning under them.
        fit = .init(bar: 56, catalog: 232.4, foot: 148)
        XCTAssertEqual(fit.height, 437)
        XCTAssertEqual(CoachModelSheetLayout.detents(fit: fit, searchable: false), [.height(437)])

        // A provider with a shorter list keeps the sheet as tall as the
        // tallest one's, the room left over under everything.
        fit = .init(bar: 56, catalog: 100.4, foot: 148, slack: 132)
        XCTAssertEqual(fit.height, 437)

        // Two pages: as tall as the taller one.
        fit = .init(bar: 56, catalog: 300, foot: 0, aside: 180)
        XCTAssertEqual(fit.height, 356)
        fit = .init(bar: 56, catalog: 120, foot: 0, aside: 320)
        XCTAssertEqual(fit.height, 376)

        // A catalog long enough to search takes the whole height.
        XCTAssertEqual(CoachModelSheetLayout.detents(fit: fit, searchable: true), [.large])
        XCTAssertEqual(CoachModelSheetLayout.detents(fit: fit, searchable: false, pushed: true), [.large],
                       "a provider's page pushed over the models gets the room of a page")
    }

    func testTheRecheckDoesNotComeAndGoWithTheListedProvider() {
        // What the sheet's foot holds is the same whichever provider is
        // listed, so a tap on the control never changes the sheet's height.
        XCTAssertFalse(CoachModelSheet.needsRecheck(stale: false, working: [true, true, true]))
        XCTAssertTrue(CoachModelSheet.needsRecheck(stale: false, working: [true, false, true]),
                      "one broken provider is enough, listed or not")
        XCTAssertTrue(CoachModelSheet.needsRecheck(stale: true, working: [true, true]))
    }

    func testTheSheetKeepsRoomForTheTallestProvidersList() {
        typealias Layout = CoachModelSheetLayout
        let heights: [CoachModelProvider: CGFloat] = [.anthropic: 220, .cursor: 132, .chatGPT: 88]
        XCTAssertEqual(Layout.slack(heights: heights, listed: .anthropic, searching: false), 0)
        XCTAssertEqual(Layout.slack(heights: heights, listed: .cursor, searching: false), 88)
        XCTAssertEqual(Layout.slack(heights: heights, listed: .chatGPT, searching: false), 132)
        XCTAssertEqual(Layout.slack(heights: heights, listed: .chatGPT, searching: true), 0, "a search lists matches")
        XCTAssertEqual(Layout.slack(heights: [:], listed: .cursor, searching: false), 0, "nothing measured yet")
        // Whichever provider is listed, the sheet is one height.
        let total = Set(heights.keys.map { listed -> CGFloat? in
            Layout.Fit(bar: 56, catalog: 60 + (heights[listed] ?? 0), foot: 148,
                       slack: Layout.slack(heights: heights, listed: listed, searching: false)).height
        })
        XCTAssertEqual(total, [484])
    }

    func testReasoningFollowsTheModelsAndIsHeldAtTheFootOnlyWhileTheyScroll() {
        typealias Layout = CoachModelSheetLayout
        XCTAssertFalse(Layout.pinsFoot(fit: .init(), viewport: 0, accessibilitySize: false), "until measured")
        XCTAssertFalse(Layout.pinsFoot(fit: .init(bar: 56, catalog: 280, foot: 150), viewport: 430, accessibilitySize: false),
                       "everything fits: reasoning comes straight after the models, with no hole above it")
        XCTAssertFalse(Layout.pinsFoot(fit: .init(bar: 56, catalog: 90, foot: 150, slack: 190), viewport: 430,
                                       accessibilitySize: false),
                       "a provider with few models leaves its spare room under reasoning")
        XCTAssertTrue(Layout.pinsFoot(fit: .init(bar: 56, catalog: 900, foot: 150), viewport: 600, accessibilitySize: false),
                      "a long list scrolls over a short foot")
        XCTAssertFalse(Layout.pinsFoot(fit: .init(bar: 56, catalog: 420, foot: 380), viewport: 600, accessibilitySize: false),
                       "a tall foot would leave the models a strip")
        XCTAssertFalse(Layout.pinsFoot(fit: .init(bar: 56, catalog: 280, foot: 150), viewport: 430, accessibilitySize: true))
    }

    func testTheRenameFieldOpensWithTheOldTitleSelected() {
        XCTAssertTrue(ThreadListLogic.selectsWholeTitle(field: "Easy week plan", title: "Easy week plan"))
        XCTAssertFalse(ThreadListLogic.selectsWholeTitle(field: "run", title: "Easy week plan"),
                       "another field (the list's search) is left alone")
        XCTAssertFalse(ThreadListLogic.selectsWholeTitle(field: nil, title: "Easy week plan"))
        XCTAssertFalse(ThreadListLogic.selectsWholeTitle(field: "", title: ""))
    }

    func testFewChoicesAreSegmentsAndManyAreAPopUp() {
        XCTAssertLessThan(ChoiceControlRules.tightInset, ChoiceControlRules.labelInset,
                          "equal segments are tried closer set before uneven ones")
        XCTAssertTrue(ChoiceControlRules.allowsSegments(count: 3), "Low, Medium, High")
        XCTAssertTrue(ChoiceControlRules.allowsSegments(count: 5))
        XCTAssertFalse(ChoiceControlRules.allowsSegments(count: 6), "None to Max is one pop-up, never a second checklist")
    }

    func testEqualSegmentsAreTriedRoomiestFirstAndNeverFlushToTheEdge() {
        let fits = ChoiceControlRules.equalFits
        XCTAssertEqual(fits.first?.inset, ChoiceControlRules.labelInset)
        XCTAssertEqual(fits.map(\.inset), fits.map(\.inset).sorted(by: >), "each try is closer set than the one before")
        XCTAssertEqual(fits.last?.inset, ChoiceControlRules.snugInset)
        XCTAssertGreaterThan(ChoiceControlRules.snugInset, 0, "a name never touches its segment's edge")
        XCTAssertLessThan(ChoiceControlRules.snugMarkGap, ChoiceControlRules.markGap)
        XCTAssertGreaterThan(ChoiceControlRules.snugMarkGap, 0)
    }

    @MainActor
    func testTheModelSheetIsPresentedByItsHostForTheButtonThatAsked() {
        let host = CoachModelSheetHost()
        XCTAssertFalse(host.isPresented)
        let store = CoachModelStore()
        host.present(store)
        XCTAssertTrue(host.isPresented)
        XCTAssertTrue(host.store === store, "the sheet shows the asking button's models")
        // Closed and asked for again, as a button built again does.
        host.isPresented = false
        host.present(store)
        XCTAssertTrue(host.isPresented)
    }

    func testSegmentsFillTheColumn() {
        XCTAssertEqual(SegmentRow.widths(ideal: [40, 60, 80], equal: true, offered: 300), [100, 100, 100])
        XCTAssertEqual(SegmentRow.widths(ideal: [40, 60, 80], equal: true, offered: nil), [80, 80, 80],
                       "the width it needs, which decides whether it fits")
        XCTAssertEqual(SegmentRow.widths(ideal: [40, 60, 80], equal: false, offered: nil), [40, 60, 80])
        XCTAssertEqual(SegmentRow.widths(ideal: [40, 60, 80], equal: false, offered: 210), [50, 70, 90],
                       "spare room is shared out evenly")
        XCTAssertEqual(SegmentRow.widths(ideal: [40, 60, 80], equal: false, offered: 120), [40, 60, 80],
                       "never squeezed: the pop-up takes over instead")
        XCTAssertTrue(SegmentRow.widths(ideal: [], equal: true, offered: 300).isEmpty)
    }

    @MainActor
    func testTheListedProviderOutlivesASheetPresentedAgainButNotAClosedOne() async throws {
        let lens = CoachModelSheetLens()
        lens.provider = .cursor
        // iPhone Duo opens: the sheet goes and comes straight back.
        lens.sheetDisappeared()
        lens.sheetAppeared()
        try await Task.sleep(for: CoachModelSheetLens.grace + .milliseconds(200))
        XCTAssertEqual(lens.provider, .cursor)
        // Closed for good: the next sheet starts on the chosen model's provider.
        lens.sheetDisappeared()
        try await Task.sleep(for: CoachModelSheetLens.grace + .milliseconds(200))
        XCTAssertNil(lens.provider)
    }

    // MARK: Helpers

    private static func detail(_ id: Int) -> ChatThreadDetail {
        ChatThreadDetail(thread: .init(id: id, title: "Thread \(id)"), messages: [
            ChatMessage(id: id * 10, role: .user, content: "Question \(id)", createdAt: Date(timeIntervalSince1970: 0)),
        ])
    }

    private static func api() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ThreadStubProtocol.self]
        return APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: URLSession(configuration: configuration))
    }
}

/// Answers thread requests and remembers them.
private final class ThreadStubProtocol: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let body: String
    }

    private static let lock = NSLock()
    private static var seen: [Seen] = []
    private static var delay: TimeInterval = 0
    private static var failing: Set<Int> = []

    static var requests: [Seen] { lock.withLock { seen } }

    static func reset(delay: TimeInterval = 0, failing: Set<Int> = []) {
        lock.withLock {
            seen = []
            self.delay = delay
            self.failing = failing
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private static func body(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let sent = Self.body(of: request)
        let (delay, failing) = Self.lock.withLock {
            Self.seen.append(Seen(method: method, path: path, body: sent))
            return (Self.delay, Self.failing)
        }
        let id = Int(path.dropFirst("/api/threads/".count)) ?? 0
        let status = failing.contains(id) ? 500 : 200
        let title = method == "PATCH"
            ? ((try? JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])?["title"] as? String ?? "")
                .trimmingCharacters(in: .whitespaces)
            : "Thread \(id)"
        let payload = #"{"thread":{"id":\#(id),"title":"\#(title)"},"messages":[]}"#
        let answer = { [weak self] in
            guard let self, let url = self.request.url else { return }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(payload.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: answer)
        } else {
            answer()
        }
    }

    override func stopLoading() {}
}
