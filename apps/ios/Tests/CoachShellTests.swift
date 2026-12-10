import XCTest
@testable import Coach

/// The Coach shell's pure logic: the sidebar's width (clamping, the snap onto
/// the fold), the drawer's geometry, and the transcript cache's eviction.
final class CoachShellTests: XCTestCase {
    private let duoHinge: ClosedRange<CGFloat> = 455 ... 495

    // MARK: Sidebar width

    func testSidebarOnAFoldOpensAsTheLeftPageAndDragsNarrower() throws {
        let metrics = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 867, hinge: duoHinge))
        XCTAssertEqual(metrics.range, 280 ... 495, "never wider than the left page")
        XCTAssertTrue(metrics.isResizable, "George asked for a draggable divider on the open Duo")
        XCTAssertEqual(metrics.defaultWidth, 495)
        XCTAssertEqual(metrics.width(stored: nil), 495)
        XCTAssertEqual(metrics.width(stored: 0), 495, "nothing saved is the default")
        XCTAssertEqual(metrics.width(stored: 360), 360, "a saved narrower width is kept")
        XCTAssertEqual(metrics.resting(120), 280)
        XCTAssertEqual(metrics.resting(400), 400, "the edge stays under the finger away from the fold")
        XCTAssertEqual(metrics.resting(431), 431, "just outside the snap")
        for proposed in stride(from: CGFloat(432), through: 900, by: 1) {
            XCTAssertEqual(metrics.resting(proposed), 495, "near or past the fold lands on its far side: \(proposed)")
        }
    }

    func testSidebarCanBeHiddenWithOrWithoutAFold() throws {
        let duo = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 867, hinge: duoHinge))
        XCTAssertTrue(duo.canHide, "the open Duo needs a way to close the list")
        XCTAssertTrue(duo.isHidden(collapsed: true))
        XCTAssertFalse(duo.isHidden(collapsed: false))
        let pad = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 1_024, hinge: nil))
        XCTAssertTrue(pad.canHide)
        XCTAssertTrue(pad.isHidden(collapsed: true))
        XCTAssertFalse(pad.isHidden(collapsed: false))
    }

    func testSidebarWidthIsClampedToItsRange() throws {
        let metrics = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 1_024, hinge: nil))
        XCTAssertTrue(metrics.isResizable)
        XCTAssertEqual(metrics.resting(120), 280, "never narrower than a title and a preview need")
        XCTAssertEqual(metrics.width(stored: 400), 400, "a saved width inside the range is kept")
        XCTAssertEqual(metrics.width(stored: 9_000), 480, "a width saved on a wider display is brought back in")
    }

    func testSidebarWithoutAFoldIsBoundedByTheConversation() throws {
        let pad = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 1_024, hinge: nil))
        XCTAssertEqual(pad.range, 280 ... 480)
        XCTAssertEqual(pad.defaultWidth, 360)
        XCTAssertEqual(pad.resting(470), 470, "the edge stays under the finger")

        // The inner display held upright: 662 pt across, a horizontal fold.
        let upright = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 662, hinge: nil))
        XCTAssertEqual(upright.range, 280 ... 326, "the conversation keeps its 336 pt")
        XCTAssertEqual(upright.defaultWidth, 300)
        XCTAssertEqual(upright.resting(500), 326)
    }

    func testAHingeThatWouldStarveTheConversationIsIgnored() throws {
        let metrics = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 867, hinge: 700 ... 740))
        XCTAssertNil(metrics.hinge)
        XCTAssertEqual(metrics.range, 280 ... 480)
        XCTAssertEqual(metrics.defaultWidth, 312.12, accuracy: 0.01)
    }

    func testANarrowContainerHasNoSidebar() {
        XCTAssertNil(CoachSidebarLayout.Metrics(container: 386, hinge: nil), "the folded display: a drawer")
        XCTAssertNil(CoachSidebarLayout.Metrics(container: 615, hinge: nil))
        XCTAssertNotNil(CoachSidebarLayout.Metrics(container: 616, hinge: nil))
        XCTAssertNil(CoachSidebarLayout.Metrics(container: 0, hinge: nil), "not measured yet")
    }

    // MARK: Drawer

    func testDrawerLeavesAStripOfTheConversationInView() {
        XCTAssertEqual(CoachSidebarLayout.drawerWidth(container: 386), 330, "iPhone Duo folded, beside the rail")
        XCTAssertEqual(CoachSidebarLayout.drawerWidth(container: 402), 346, "iPhone 18 Pro")
        XCTAssertEqual(CoachSidebarLayout.drawerWidth(container: 440), 360, "never wider than a list needs")
        XCTAssertEqual(CoachSidebarLayout.drawerWidth(container: 280), 240)
        XCTAssertEqual(CoachSidebarLayout.drawerWidth(container: 0), 320, "before the container is measured")
    }

    func testDrawerFollowsTheFingerWithinItsWidth() {
        XCTAssertEqual(CoachSidebarLayout.drawerOffset(-30, width: 330), 0)
        XCTAssertEqual(CoachSidebarLayout.drawerOffset(120, width: 330), 120)
        XCTAssertEqual(CoachSidebarLayout.drawerOffset(500, width: 330), 330)
    }

    func testDrawerSettlesWhereAShortThrowWouldCarryIt() {
        let width: CGFloat = 330
        XCTAssertTrue(CoachSidebarLayout.drawerSettlesOpen(offset: 200, velocity: 0, width: width), "past half")
        XCTAssertFalse(CoachSidebarLayout.drawerSettlesOpen(offset: 120, velocity: 0, width: width), "short of half")
        XCTAssertTrue(CoachSidebarLayout.drawerSettlesOpen(offset: 40, velocity: 900, width: width), "a flick opens it")
        XCTAssertFalse(CoachSidebarLayout.drawerSettlesOpen(offset: 300, velocity: -900, width: width), "a flick back closes it")
    }

    func testOnlyASidewaysDragFromTheEdgeStripOpensTheDrawer() {
        XCTAssertTrue(DrawerEdgeRules.startsInStrip(x: 0))
        XCTAssertTrue(DrawerEdgeRules.startsInStrip(x: 24))
        XCTAssertFalse(DrawerEdgeRules.startsInStrip(x: 25), "a chart or a table further in keeps its own drags")
        XCTAssertTrue(DrawerEdgeRules.opens(velocity: CGVector(dx: 300, dy: 80)))
        XCTAssertFalse(DrawerEdgeRules.opens(velocity: CGVector(dx: 80, dy: 300)), "a scroll that starts at the edge")
        XCTAssertFalse(DrawerEdgeRules.opens(velocity: CGVector(dx: -300, dy: 0)), "leftwards opens nothing")
        XCTAssertFalse(DrawerEdgeRules.opens(velocity: .zero))
    }

    func testASidebarEdgeDragStartsOnTheEdgeAndHeadsTheRightWay() {
        let strip = DrawerEdgeRules.sidebarStrip(edge: 495)
        XCTAssertEqual(strip, 483 ... 507)
        XCTAssertFalse(strip.contains(470), "the list's rows keep their swipes")
        XCTAssertFalse(strip.contains(519), "the conversation's text starts clear of it")
        let left = CGVector(dx: -300, dy: 40), right = CGVector(dx: 300, dy: 40)
        XCTAssertTrue(DrawerEdgeRules.begins(velocity: left, direction: .either), "resizes either way")
        XCTAssertTrue(DrawerEdgeRules.begins(velocity: right, direction: .either))
        XCTAssertFalse(DrawerEdgeRules.begins(velocity: CGVector(dx: 40, dy: -300), direction: .either),
                       "a scroll that starts on the edge still scrolls")
        XCTAssertTrue(DrawerEdgeRules.begins(velocity: left, direction: .trailing, rightToLeft: true))
        XCTAssertFalse(DrawerEdgeRules.begins(velocity: right, direction: .trailing, rightToLeft: true))
    }

    @MainActor
    func testDrawerModelTracksADragFromWhereItStarted() {
        let drawer = CoachDrawerModel()
        XCTAssertFalse(drawer.isRevealed)
        drawer.drag(translation: 100, width: 330)
        drawer.drag(translation: 180, width: 330)
        XCTAssertEqual(drawer.offset, 180, "translation is measured from the start of the drag, not accumulated")
        XCTAssertEqual(drawer.progress(width: 330), 180 / 330, accuracy: 0.0001)
        XCTAssertTrue(drawer.isRevealed)
        drawer.endDrag(velocity: 0, width: 330)
        XCTAssertTrue(drawer.isOpen)
        XCTAssertEqual(drawer.offset, 330)

        // Dragging the open page back starts from the open position.
        drawer.drag(translation: -250, width: 330)
        XCTAssertEqual(drawer.offset, 80)
        drawer.endDrag(velocity: 0, width: 330)
        XCTAssertFalse(drawer.isOpen)
        XCTAssertEqual(drawer.offset, 0)

        drawer.toggle(width: 330)
        XCTAssertTrue(drawer.isOpen)
        drawer.liveSidebarWidth = 400
        drawer.reset()
        XCTAssertFalse(drawer.isOpen)
        XCTAssertEqual(drawer.offset, 0)
        XCTAssertNil(drawer.liveSidebarWidth)
    }

    // MARK: Transcript cache

    func testRecentCacheDropsTheLeastRecentlyUsed() {
        var cache = RecentCache<Int, String>(capacity: 3)
        cache.insert("a", for: 1)
        cache.insert("b", for: 2)
        cache.insert("c", for: 3)
        XCTAssertEqual(cache.value(for: 1), "a", "reading 1 makes it the newest")
        cache.insert("d", for: 4)
        XCTAssertFalse(cache.contains(2), "2 was the least recently used")
        XCTAssertEqual(cache.order, [3, 1, 4])
        XCTAssertEqual(cache.count, 3)
    }

    func testRecentCacheReplacesInPlaceAndForgets() {
        var cache = RecentCache<Int, String>(capacity: 2)
        cache.insert("a", for: 1)
        cache.insert("b", for: 2)
        cache.insert("a2", for: 1)
        XCTAssertEqual(cache.count, 2, "replacing a key evicts nothing")
        XCTAssertEqual(cache.order, [2, 1])
        XCTAssertEqual(cache.value(for: 1), "a2")
        cache.remove(2)
        XCTAssertNil(cache.value(for: 2))
        XCTAssertEqual(cache.order, [1])
        cache.remove(99)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertTrue(cache.order.isEmpty)
        XCTAssertEqual(RecentCache<Int, String>(capacity: 0).capacity, 1, "a cache always holds one")
    }

    func testTranscriptCacheKeepsTheMostRecentConversations() {
        let cache = ChatTranscriptCache()
        func detail(_ id: Int) -> ChatThreadDetail {
            ChatThreadDetail(thread: .init(id: id, title: "Thread \(id)"), messages: [
                ChatMessage(id: id * 10, role: .user, content: "Question \(id)", createdAt: Date(timeIntervalSince1970: 0)),
            ])
        }
        for id in 1 ... ChatTranscriptCache.capacity { cache.store(detail(id), for: id) }
        XCTAssertEqual(cache.transcript(for: 1)?.messages.first?.content, "Question 1")
        cache.store(detail(100), for: 100)
        XCTAssertTrue(cache.contains(1), "just read, so kept")
        XCTAssertFalse(cache.contains(2), "the oldest unread one went")
        cache.remove(100)
        XCTAssertNil(cache.transcript(for: 100), "a deleted conversation is forgotten")
        cache.removeAll()
        XCTAssertFalse(cache.contains(1))
    }

    @MainActor
    func testTranscriptCacheEmptiesOnAMemoryWarning() {
        let cache = ChatTranscriptCache()
        cache.store(ChatThreadDetail(thread: .init(id: 1, title: nil), messages: []), for: 1)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(cache.contains(1))
    }

    func testTheConversationListIsRememberedBetweenTheSidebarAndTheDrawer() {
        let cache = ChatTranscriptCache()
        XCTAssertNil(cache.threadList, "nothing loaded yet")
        let loadedAt = Date(timeIntervalSince1970: 1_000)
        let threads = [ChatThread(id: 7, title: "Easy week", updatedAt: loadedAt, messageCount: 2, lastPreview: nil)]
        cache.remember(threads, loadedAt: loadedAt)
        XCTAssertEqual(cache.threadList?.threads.map(\.id), [7])
        XCTAssertEqual(cache.threadList?.loadedAt, loadedAt, "its age carries over, so a stale list still reloads")
        cache.removeAll()
        XCTAssertNil(cache.threadList, "another account never sees this one's list")
    }
}
