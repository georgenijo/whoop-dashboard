import SwiftUI
import XCTest
@testable import Coach

/// The layout rules of the Activity, Plans and Today polish pass: a ground
/// that sinks as the page scrolls, room for a floating tab bar at a page's
/// end, a pushed page under the system's title, a ground that eases out at
/// the hinge, and sport names as a person writes them.
@MainActor
final class ActivityPolishTests: XCTestCase {
    private let folded = PaneGeometry.resolve(size: CGSize(width: 402, height: 812), isRegular: false)

    // MARK: The ground sinks as the page scrolls

    func testTheGroundSinksThreeTimesAsFastAsThePageScrolls() {
        XCTAssertEqual(WholeRows.sunk(scrolled: 0, rest: 300, full: 600), 0, "At rest the ground stands")
        XCTAssertEqual(WholeRows.sunk(scrolled: 20, rest: 300, full: 600), 60)
        XCTAssertEqual(WholeRows.sunk(scrolled: 400, rest: 300, full: 600), 300, "It sinks no further than the room it held")
        XCTAssertEqual(WholeRows.sunk(scrolled: -40, rest: 300, full: 600), 0, "A pull past the top does not lift it")
        XCTAssertEqual(WholeRows.sunk(scrolled: 50, rest: 600, full: 500), 0, "No ground, nothing to sink")
    }

    func testTheWindowGrowsByWhatTheGroundGaveUp() {
        XCTAssertEqual(WholeRows.visibleHeight(rest: 300, sunk: 0, full: 600), 300)
        XCTAssertEqual(WholeRows.visibleHeight(rest: 300, sunk: 60, full: 600), 360)
        XCTAssertEqual(WholeRows.visibleHeight(rest: 300, sunk: 900, full: 600), 600, "Never past the page")
    }

    // MARK: Room under a floating tab bar

    func testAPagesLastLineScrollsClearOfATabBar() {
        var pane = folded
        XCTAssertEqual(pane.scrollEndInset, PaneGeometry.capsuleBottomInset, "No bar: the inset every page keeps")
        pane.bottomBar = 83
        XCTAssertEqual(pane.scrollEndInset, PaneGeometry.capsuleBottomInset + 83, "A bar's height is added, not swallowed")
    }

    // MARK: Under the system's title

    func testAOneColumnPageTakesTheSystemTitlesEdges() {
        let own = folded.underSystemTitle(false)
        XCTAssertEqual(own, folded, "Where the page draws its title nothing moves")
        let system = folded.underSystemTitle(true)
        XCTAssertEqual(system.leftPage, PaneGeometry.systemTitleInset ... 402 - PaneGeometry.systemTitleInset)
        XCTAssertEqual(system.size, folded.size)

        let landscape = PaneGeometry.resolve(size: CGSize(width: 951, height: 670), isRegular: true)
        XCTAssertEqual(landscape.underSystemTitle(true), landscape, "Two pages keep their own edges")
    }

    func testAPageUnderTheSystemTitleStartsRightBelowIt() {
        XCTAssertEqual(folded.foldedContentTop(drawsTitle: false), Theme.Spacing.xxs)
        XCTAssertEqual(folded.foldedContentTop(drawsTitle: true), folded.titleTop)
        let compact = PaneGeometry.resolve(size: CGSize(width: 458, height: 667), isRegular: false)
        XCTAssertEqual(compact.foldedContentTop(drawsTitle: true), 20)
        XCTAssertEqual(compact.foldedContentTop(), 20, "A page draws its own title unless told otherwise")
    }

    // MARK: The ground at the hinge

    func testAGroundEasesOutOnlyWhereItStopsAtTheFoldBand() throws {
        let landscape = PaneGeometry.resolve(size: CGSize(width: 951, height: 670), isRegular: true)
        try XCTSkipIf(landscape.band == nil, "This size reports no fold band")
        let atBand = CGSize(width: landscape.bleedTrailing, height: landscape.size.height)
        let layout = LandformShape.Layout.pane(landscape, frame: atBand)
        XCTAssertEqual(layout.trailingEase, atBand.width - layout.nowX, "From the last reading to the band")
        XCTAssertGreaterThan(layout.trailingEase, 0)
        XCTAssertEqual(LandformShape.Layout.pane(landscape, frame: landscape.size).trailingEase, 0,
                       "A ground that runs across the display is whole to its edge")
        XCTAssertEqual(LandformShape.Layout.pane(folded, frame: folded.size).trailingEase, 0,
                       "One column runs off the display's edge")
    }

    func testTheGroundFadesOutOverItsLastPointsAtTheBand() {
        let stops = LandformShape.trailingFadeStops(width: 400, ease: 40)
        XCTAssertEqual(stops.first?.location, 0)
        XCTAssertEqual(stops.last?.location ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(stops[1].location, 0.9, accuracy: 1e-9, "Whole until the ease starts, 40 pt from the edge")
        XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted(), "Stops run in order")
        XCTAssertEqual(stops.count, 10, "A smoothstep, not a straight ramp")
        // No ease: the ground is whole to its edge.
        XCTAssertEqual(LandformShape.trailingFadeStops(width: 400, ease: 0).count, 2)
        XCTAssertEqual(LandformShape.trailingFadeStops(width: 0, ease: 40).count, 2)
    }

    // MARK: Sport names

    func testSportsReadAsAPersonWritesThem() {
        XCTAssertEqual(TrendsFormat.sport("functional-fitness"), "Functional fitness")
        XCTAssertEqual(TrendsFormat.sport("functional_fitness"), "Functional fitness")
        XCTAssertEqual(TrendsFormat.sport("Functional-Fitness"), "Functional fitness")
        XCTAssertEqual(TrendsFormat.sport("hiit"), "HIIT")
        XCTAssertEqual(TrendsFormat.sport("trail_running"), "Trail running")
        XCTAssertEqual(TrendsFormat.sport(nil), "Workout")
        XCTAssertEqual(TrendsFormat.sport("--"), "Workout")
        XCTAssertEqual(TrendsFormat.sportInSentence("functional-fitness"), "functional fitness")
        XCTAssertEqual(TrendsFormat.sportInSentence("hiit"), "HIIT", "An acronym keeps its capitals inside a sentence")
    }

    // MARK: Fixtures

    func testScaleFixturesCarryAPlanByCoachAndOneByTheUser() throws {
        let json = try XCTUnwrap(UIFixtures.body(for: "/api/plans", scale: true))
        let response = try JSONDecoder().decode(PlansResponse.self, from: Data(json.utf8))
        XCTAssertEqual(Set(response.plans.map(\.createdBy)), [.coach, .user])
        XCTAssertEqual(response.recovery?.week.count, 7, "A week of recovery, so the page stands on its ground")
        XCTAssertNotNil(response.recovery?.today)
        let coach = try XCTUnwrap(response.plans.first { $0.createdBy == .coach })
        XCTAssertGreaterThanOrEqual(coach.plan.days.count, 6, "Enough sessions to scroll a folded page")
        XCTAssertTrue(coach.plan.days.contains { $0.exercises.isEmpty }, "A rest day among them")
        XCTAssertNotNil(coach.plan.why)
        XCTAssertEqual(UIFixtures.body(for: "/api/plans", scale: true), json, "The same every run")
    }
}
