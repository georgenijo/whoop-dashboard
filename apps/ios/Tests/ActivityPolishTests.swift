import SwiftUI
import XCTest
@testable import Coach

/// The layout rules of the Activity, Plans and Today polish pass: a ground
/// that sinks as the page scrolls, room for a floating tab bar at a page's
/// end, a pushed page under the system's title, a ground that falls away at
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

    func testAWindowOverTwoColumnsNeverRestsPartwayDownARow() {
        // Left column: a two-line heading to 196, a row to 254. Right column:
        // a heading to 168, rows to 226 and 284.
        let bottoms: [CGFloat] = [196, 254, 168, 226, 284]
        let spans: [ClosedRange<CGFloat>] = [120...196, 196...254, 120...168, 168...226, 226...284]
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [196, 168], spans: spans,
                                            available: 262, rowPitch: 58), 262,
                       "254 ends the left row but cuts the right one: the window keeps its height and fades")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [196, 168], spans: spans,
                                            available: 290, rowPitch: 58), 284)
        // Rows that end level are a place to rest.
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [58, 116, 58, 116], spans: [0...58, 58...116, 0...58, 58...116],
                                            available: 130, rowPitch: 58), 116)
    }

    func testAWindowOverAStandingGroundGrowsToItsFloorOnceScrolled() {
        // Resting on a whole row 44 pt short of the floor; the ground stands.
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 0, full: 678, scrolled: 0, floor: 444), 400)
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 0, full: 678, scrolled: 10, floor: 444), 410)
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 0, full: 678, scrolled: 200, floor: 444), 444,
                       "No further than the text may reach above the ground")
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 0, full: 678, scrolled: -30, floor: 444), 400)
        // A ground that sinks takes the window with it, past the floor.
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 90, full: 678, scrolled: 30, floor: 444), 490)
        XCTAssertEqual(WholeRows.visibleHeight(rest: 400, sunk: 278, full: 678, scrolled: 120, floor: 444), 678)
    }

    func testMarksOnASinkingGroundAreGoneBeforeTheBar() {
        // A phone's bar: top 791 down an 874 pt frame.
        var phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), band: nil, isRegular: false)
        phone.bottomBar = 83
        let barTop = LandformShape.Layout.pane(phone, frame: phone.size).barTop
        XCTAssertEqual(barTop, 791)
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 0, barTop: barTop), 1, "At rest")
        XCTAssertEqual(WholeRows.markOpacity(bottom: 790, sunk: 0, barTop: barTop), 1, "A ground that stands is left alone")
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 60, barTop: barTop), 1)
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 87, barTop: barTop), 0.5)
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 91, barTop: barTop), 0, "Gone as it reaches the glass")
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 200, barTop: barTop), 0)
        // With no bar the marks sink with the ground.
        phone.bottomBar = 0
        XCTAssertNil(LandformShape.Layout.pane(phone, frame: phone.size).barTop)
        XCTAssertEqual(WholeRows.markOpacity(bottom: 700, sunk: 200, barTop: nil), 1)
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

        let landscape = PaneGeometry.resolve(size: CGSize(width: 951, height: 670), hinge: 455...495, isRegular: true)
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

    func testTheGroundEndsLevelAtTheBandWithARoundedShoulder() {
        let from = CGPoint(x: 360, y: 100)
        var eased = Path()
        eased.move(to: CGPoint(x: 0, y: 300))
        eased.addLine(to: CGPoint(x: 0, y: 100))
        eased.addLine(to: from)
        LandformShape.addTrailingEnd(to: &eased, from: from, tail: 400, bottom: 300, eases: true)
        eased.closeSubpath()
        // Nothing falls after the last reading: the ground is level to the
        // band, less only the shoulder's corner.
        let radius = LandformShape.shoulderRadius
        for x in stride(from: CGFloat(361), through: 400 - radius, by: 3) {
            XCTAssertTrue(eased.contains(CGPoint(x: x, y: 101)), "Level at the last reading at x \(x)")
        }
        XCTAssertTrue(eased.contains(CGPoint(x: 399, y: 100 + radius + 1)), "Whole beside the band under the shoulder")
        XCTAssertFalse(eased.contains(CGPoint(x: 399.5, y: 100.5)), "The corner is rounded")
        XCTAssertTrue(eased.contains(CGPoint(x: 398, y: 296)), "It meets the band at its foot")
        XCTAssertLessThanOrEqual(eased.boundingRect.maxX, 400.01, "Nothing crosses into the band")
        XCTAssertGreaterThanOrEqual(eased.boundingRect.minY, 99.99, "Nothing rises above the last reading")

        // With less room than the radius the shoulder shrinks to fit.
        var tight = Path()
        tight.move(to: CGPoint(x: 0, y: 300))
        tight.addLine(to: CGPoint(x: 396, y: 100))
        LandformShape.addTrailingEnd(to: &tight, from: CGPoint(x: 396, y: 100), tail: 400, bottom: 300, eases: true)
        tight.closeSubpath()
        XCTAssertLessThanOrEqual(tight.boundingRect.maxX, 400.01)

        var whole = Path()
        whole.move(to: CGPoint(x: 0, y: 300))
        whole.addLine(to: CGPoint(x: 0, y: 100))
        whole.addLine(to: from)
        LandformShape.addTrailingEnd(to: &whole, from: from, tail: 400, bottom: 300, eases: false)
        whole.closeSubpath()
        XCTAssertTrue(whole.contains(CGPoint(x: 399.5, y: 100.5)), "Off the display's edge the ground is whole")
    }

    // MARK: A count's ground

    func testACountsGroundIsScaledFromZero() throws {
        // A year of five to nine sessions a week.
        let values: [Double] = (0..<48).map { [5, 7, 9, 6, 8, 7][$0 % 6] }
        let samples = values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
        let layout = LandformShape.Layout.pane(folded, frame: folded.size)
        let relative = try XCTUnwrap(LandformShape.make(samples: samples, days: 48, average: 7, layout: layout,
                                                         sigma: LandformShape.Sigma.weekly))
        let counted = try XCTUnwrap(LandformShape.make(samples: samples, days: 48, average: 7, layout: layout,
                                                        sigma: LandformShape.Sigma.weekly, scaleFloor: 0))
        func relief(_ shape: LandformShape) -> CGFloat {
            (shape.points.map(\.y).max() ?? 0) - (shape.points.map(\.y).min() ?? 0)
        }
        XCTAssertLessThan(relief(counted), relief(relative) * 0.6,
                          "Small week-to-week changes are not stretched over the whole band")
        // Zero sits on the ground's floor, so the average stands in proportion.
        let floorY = layout.size.height - layout.floor
        let topY = layout.size.height - layout.band
        let averageY = try XCTUnwrap(counted.averageY)
        XCTAssertGreaterThan(floorY - averageY, (floorY - topY) * 0.6, "7 of a 9 at most")
        // A ridge that crosses its average all the way along: the label rises clear of it.
        let swings = (0..<48).map { LandformShape.Sample(day: $0, value: ($0 / 3) % 2 == 0 ? 11 : 3) }
        let crossing = try XCTUnwrap(LandformShape.make(samples: swings, days: 48, average: 7, layout: layout,
                                                         sigma: LandformShape.Sigma.exact, scaleFloor: 0))
        let top = try XCTUnwrap(crossing.averageY) - LandformShape.Layout.averageLabelRise
        XCTAssertEqual(crossing.averageLabelPlacement(width: 110, top: top, height: 16, leading: 24, trailing: 378).overlap,
                       .straddling, "With nowhere to go it was drawn through the ridge")
        let raised = crossing.averageLabelPlacement(width: 110, top: top, height: 16, leading: 24, trailing: 378, maxRise: 60)
        XCTAssertEqual(raised.overlap, .clear)
        XCTAssertGreaterThan(raised.rise, 0)
        XCTAssertEqual(crossing.overlap(x: 24, top: top - raised.rise, width: 110, height: 16), .clear)
        // A reading below the floor still fits on the scale.
        let below = samples + [LandformShape.Sample(day: 47, value: -2)]
        let shape = try XCTUnwrap(LandformShape.make(samples: below, days: 48, average: nil, layout: layout, scaleFloor: 0))
        XCTAssertLessThanOrEqual(shape.points.map(\.y).max() ?? 0, floorY + 0.5)
    }

    // MARK: A bar over the foot of the inner display

    func testPortraitLiftsItsLabelsAboveABarAndKeepsTheRidgesTop() {
        var portrait = PaneGeometry.resolve(size: CGSize(width: 662, height: 941), band: 451...491, isRegular: true)
        let bare = LandformShape.Layout.pane(portrait, frame: portrait.size)
        XCTAssertEqual(bare.labelLift, 0)
        portrait.bottomBar = 83
        let lifted = LandformShape.Layout.pane(portrait, frame: portrait.size)
        XCTAssertEqual(29 + lifted.labelLift, 83 + 8, "The labels' foot rests 8 pt above the bar")
        XCTAssertEqual(lifted.band, bare.band, "The capsule sits just above the ridge: its top stays")
        XCTAssertGreaterThanOrEqual(lifted.floor, LandformShape.Layout.labelTop + lifted.labelLift,
                                    "The ground's foot rises under the labels, so they stay on the fill")
        XCTAssertGreaterThanOrEqual(lifted.band - lifted.floor, LandformShape.Layout.portraitMinimumRelief)
        // A plan's page keeps its figures on its ground the same way.
        // Its figures' foot rests 8 pt above the bar too, not half under its glass.
        let center = PlansLayout.detailLabelCenter(portrait) + lifted.labelLift
        XCTAssertEqual(center - PlansLayout.detailLabelHalfHeight, 83 + 8)
        XCTAssertGreaterThan(PlansLayout.detailGroundFloor(portrait), center + PlansLayout.detailLabelHalfHeight,
                             "The figures stay on the fill")
        XCTAssertGreaterThanOrEqual(PlansLayout.detailGroundBand(portrait) - PlansLayout.detailGroundFloor(portrait),
                                    LandformShape.Layout.portraitMinimumRelief)
        portrait.bottomBar = 0
        XCTAssertEqual(PlansLayout.detailLabelCenter(portrait), PlansLayout.detailLabelCenter)
        XCTAssertEqual(PlansLayout.detailGroundBand(portrait), PlansLayout.groundBand)
        XCTAssertEqual(PlansLayout.detailGroundFloor(portrait), PlansLayout.detailGroundFloor)
        XCTAssertEqual(PlansLayout.detailGroundBand(folded), PlansLayout.groundBand)
    }

    func testAPortraitPageUnderTheSystemTitleTakesItsEdgesAndKeepsItsHeroAboveTheBand() {
        // Under a navigation bar the page starts 122 pt down the display.
        let portrait = PaneGeometry.resolve(size: CGSize(width: 662, height: 819), band: 329...369, isRegular: true)
        let system = portrait.underSystemTitle(true)
        XCTAssertEqual(system.leftPage, PaneGeometry.regularSystemTitleInset ... 662 - PaneGeometry.regularSystemTitleInset,
                       "The page's first line starts where its title does")
        XCTAssertEqual(portrait.underSystemTitle(false), portrait)
        XCTAssertEqual(system.contentTop(drawsTitle: false), Theme.Spacing.xxs, "No room kept for a title nobody draws")
        XCTAssertEqual(system.contentTop(drawsTitle: true), system.titleTop)
        // The hero keeps its distance above the band, wherever the page starts.
        let heroTop = system.portraitHeroTop(drawsTitle: false)
        XCTAssertEqual(heroTop, PaneGeometry.portraitHeroTop - 122)
        XCTAssertLessThanOrEqual(heroTop + 168, system.portraitUpperMaxY, "A 168 pt figure ends above the fold band")
        XCTAssertEqual(system.portraitHeroTop(drawsTitle: true), PaneGeometry.portraitHeroTop)
        // A page that starts lower still keeps a line for its date above the hero.
        let low = PaneGeometry.resolve(size: CGSize(width: 662, height: 700), band: 210...250, isRegular: true)
        XCTAssertEqual(low.portraitHeroTop(drawsTitle: false), Theme.Spacing.xxs + 56)
    }

    // MARK: The folded window

    func testTheWindowNeverRestsOnAWeeksHeadingAlone() {
        // Rows end at 250 and 306, then a week's heading at 388 and its first row at 444.
        let bottoms: [CGFloat] = [250, 306, 388, 444]
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [388], available: 350, rowPitch: 56), 306,
                       "The heading has none of its rows: the window rests on the row before it")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [388], available: 450, rowPitch: 56), 444,
                       "With a row under it the heading is shown")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [388], available: 440, rowPitch: 40), 440,
                       "Too far up to rest: the window ends in its fade")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [388], headings: [388], available: 400, rowPitch: 56), 400)
    }

    func testTheWindowGivesUpNoMoreThanARowToAvoidAHeading() {
        // One row this week, then the break, last week's heading and its first row.
        let bottoms: [CGFloat] = [414, 470, 575, 631]
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [575], available: 636, rowPitch: 56), 631,
                       "The heading and its first row fit: the window shows them")
        // The first row of last week does not fit. Resting on the row before
        // the heading would leave 160 pt of empty canvas over the ground.
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: bottoms, headings: [575], available: 630, rowPitch: 56), 630,
                       "The window keeps its height and the heading passes under its fade")
        XCTAssertTrue(WholeRows.cutsContent(rowBottoms: bottoms, height: 630, available: 630), "It ends in the fade")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306, 520, 600], headings: [520], available: 560, rowPitch: 56),
                       560, "A heading alone under a long break is shown, never an empty band")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306, 420, 476], headings: [420], available: 400, rowPitch: 56),
                       400, "A heading cut by the window's foot fades with it")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306, 420, 476], headings: [420], available: 350, rowPitch: 56),
                       306, "Within a row of the last whole row, the window rests on it")
    }

    func testAGroundSinksAwayOrStandsAndNeverStopsPartWay() {
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 0, room: 300), 0, "A page whole on its first screen")
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 168, room: 233), 0,
                       "Year's three more records: the ground stands and they scroll in the window")
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 399, room: 300), 0)
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 400, room: 300), 300, "Long enough to need the room: it all goes")
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 4000, room: 300), 300, "A long log sinks it all")
        XCTAssertEqual(WholeRows.sinkLimit(overflow: .infinity, room: 300), 300, "Not measured yet")
        XCTAssertEqual(WholeRows.sinkLimit(overflow: 120, room: 0), 0, "No ground")
        XCTAssertEqual(WholeRows.sunk(scrolled: 200, rest: 300, full: 600, limit: 0), 0)
    }

    func testThePagesEndComesToRestAtTheWindowsFoot() {
        // A ground that stands: the last row stops clear of the window's 20 pt
        // fade, the content's own 32 pt of end padding counted, with or without a bar.
        XCTAssertEqual(WholeRows.endMargin(full: 678, rest: 445, sinkLimit: 0, padding: 32, fade: 20, endInset: 0), 221)
        XCTAssertEqual(WholeRows.endMargin(full: 874, rest: 640, sinkLimit: 0, padding: 32, fade: 20, endInset: 83), 222,
                       "Under a tab bar the standing ground's window is already above the bar")
        // A ground that goes: the page ends clear of the bar, and no further.
        XCTAssertEqual(WholeRows.endMargin(full: 874, rest: 640, sinkLimit: 234, padding: 32, fade: 20, endInset: 83), 83)
        XCTAssertEqual(WholeRows.endMargin(full: 678, rest: 445, sinkLimit: 233, padding: 32, fade: 20, endInset: 0), 0)
        XCTAssertEqual(WholeRows.endMargin(full: 678, rest: 678, sinkLimit: 0, padding: 24, fade: 20, endInset: 0), 0, "No ground")
        // What the scroll view keeps clear by itself is part of the room over a standing ground.
        XCTAssertEqual(WholeRows.endMargin(full: 678, rest: 445, sinkLimit: 0, padding: 32, fade: 20, endInset: 0,
                                           systemInset: 21), 200)
        XCTAssertEqual(WholeRows.endMargin(full: 874, rest: 640, sinkLimit: 234, padding: 32, fade: 20, endInset: 83,
                                           systemInset: 83), 83, "A ground that sinks ends as before")
        XCTAssertEqual(WholeRows.endPadding(rowBottoms: [200, 480], contentHeight: 512), 32)
        XCTAssertEqual(WholeRows.endPadding(rowBottoms: [200, 480], contentHeight: 2400), 0, "A lazy log's later rows")
    }

    func testFootLabelsAreGoneBeforeASinkingGroundTakesThemUnderABar() {
        XCTAssertEqual(WholeRows.footLabelOpacity(sunk: 0, lifted: true), 1)
        XCTAssertEqual(WholeRows.footLabelOpacity(sunk: 4, lifted: true), 0.5)
        XCTAssertEqual(WholeRows.footLabelOpacity(sunk: 8, lifted: true), 0, "The 8 pt between the labels and the bar")
        XCTAssertEqual(WholeRows.footLabelOpacity(sunk: 200, lifted: true), 0)
        XCTAssertEqual(WholeRows.footLabelOpacity(sunk: 200, lifted: false), 1, "No bar: they sink with the ground")
        let phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), isRegular: false)
        var barred = phone
        barred.bottomBar = 83
        XCTAssertGreaterThan(LandformShape.Layout.pane(barred, frame: barred.size).labelLift, 0)
        XCTAssertEqual(LandformShape.Layout.pane(phone, frame: phone.size).labelLift, 0)
    }

    func testAShortPageKeepsItsEndPaddingOutOfItsContent() {
        XCTAssertEqual(WholeRows.contentEnd(rowBottoms: [200, 480], contentHeight: 512), 480, "Padding is not content")
        XCTAssertEqual(WholeRows.contentEnd(rowBottoms: [200, 480], contentHeight: 2400), 2400, "A lazy log's later rows")
        XCTAssertEqual(WholeRows.contentEnd(rowBottoms: [], contentHeight: 512), 512)
    }

    // MARK: Copy

    func testAFigureStaysWithItsUnitAtALineBreak() {
        let nbsp = "\u{00A0}"
        XCTAssertEqual(HeroCaptionView.bound("274 hours and 658.1 miles of running."),
                       "274\(nbsp)hours and 658.1\(nbsp)miles of running.")
        XCTAssertEqual(HeroCaptionView.bound("4 sessions · 3h 52m"), "4\(nbsp)sessions · 3h\(nbsp)52m")
        XCTAssertEqual(HeroCaptionView.bound("Sessions in 2026."), "Sessions in 2026.")
        XCTAssertEqual(HeroCaptionView.bound("A 5.1-mile run on Sunday"), "A 5.1\u{2011}mile run on Sunday",
                       "A compound is never split after its hyphen")
        XCTAssertEqual(HeroCaptionView.bound("23 above your 30-day average."), "23\(nbsp)above your 30\u{2011}day average.")
        XCTAssertEqual(HeroCaptionView.bound("Nov 16-22"), "Nov 16-22", "A range of figures keeps its hyphen")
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

    func testTheNewestScaleFixtureRunHasARouteToDraw() throws {
        let newest = try XCTUnwrap(ScaleFixtures.workouts.first { $0.sport == "running" })
        XCTAssertTrue(newest.hasRoute)
        let json = try XCTUnwrap(ScaleFixtures.workoutDetail(id: newest.id))
        let detail = try JSONDecoder().decode(WorkoutDetail.self, from: Data(json.utf8))
        let model = RunDetailBuilder.build(detail, context: .init(units: ActivityFixtures.units))
        XCTAssertTrue(model.hasRoute, "The route plate is one tap from the top of the log")
        XCTAssertTrue(model.hasHeartRate)
    }

    func testTheScaleFixturesHistoriesEndOnTodaysFigures() throws {
        struct Point: Decodable { let date: String; let raw: Double? }
        struct Hours: Decodable { let date: String; let raw_hours: Double? }
        struct HRV: Decodable { let points: [Point] }
        struct Recovery: Decodable { let recovery_trend: [Point]; let hrv_trend: HRV; let rhr_trend: [Point] }
        struct Sleep: Decodable { let duration_trend: [Hours] }
        struct Strain: Decodable { let strain_trend: [Point] }
        struct Steps: Decodable { let steps_trend: [Point] }
        func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
            try JSONDecoder().decode(T.self, from: Data(json.utf8))
        }
        func mean(_ points: [Point]) -> Double {
            let values = points.compactMap(\.raw)
            return values.reduce(0, +) / Double(values.count)
        }
        let today = ScaleFixtures.Today.self
        for range in ["30d", "90d"] {
            let recovery = try decode(Recovery.self, ScaleFixtures.recovery(range: range))
            XCTAssertEqual(recovery.recovery_trend.count, range == "30d" ? 30 : 90)
            XCTAssertEqual(recovery.recovery_trend.last?.date, ScaleFixtures.today)
            XCTAssertEqual(recovery.recovery_trend.last?.raw, today.recovery)
            XCTAssertEqual(recovery.hrv_trend.points.last?.raw, today.hrv)
            XCTAssertEqual(recovery.rhr_trend.last?.raw, today.restingHr)
            XCTAssertEqual(mean(Array(recovery.hrv_trend.points.suffix(30))).rounded(), today.hrvAverage.rounded(),
                           "Today says the average is 62")
            XCTAssertEqual(mean(Array(recovery.rhr_trend.suffix(30))).rounded(), today.restingHrAverage)
            XCTAssertEqual(try decode(Sleep.self, ScaleFixtures.sleep(range: range)).duration_trend.last?.raw_hours,
                           today.sleepHours)
            XCTAssertEqual(try decode(Strain.self, ScaleFixtures.strain(range: range)).strain_trend.dropLast().last?.raw,
                           today.strainYesterday)
            let steps = try decode(Steps.self, ScaleFixtures.steps(range: range)).steps_trend
            XCTAssertEqual(steps.last?.raw, Double(today.stepsSoFar))
            XCTAssertEqual(steps.dropLast().last?.raw, Double(today.stepsYesterday))
        }
        // Recovery history's month is Today's own ground.
        struct Dashboard: Decodable { let recovery_trend: [Point] }
        let dashboard = try decode(Dashboard.self, ScaleFixtures.dashboard)
        let history = try decode(Recovery.self, ScaleFixtures.recovery(range: "30d"))
        XCTAssertEqual(dashboard.recovery_trend.map(\.raw), history.recovery_trend.map(\.raw))
    }

    func testTheRouteLeavesTheMapsAttributionClear() {
        // The folded plate: text edge 24, a 48 pt fade under a 300 pt map.
        let frame = MapUnder.attributionFrame(textLeading: 24, bottomFade: 48, height: 300)
        XCTAssertLessThanOrEqual(frame.minX, 24, "From the text edge the logo starts on")
        XCTAssertGreaterThanOrEqual(frame.maxX, 24 + 83, "Past the end of Legal")
        XCTAssertLessThanOrEqual(frame.maxY, 300 - 48, "Above the fade")
        XCTAssertEqual(frame.height, MapUnder.attributionSize.height)
    }
}
