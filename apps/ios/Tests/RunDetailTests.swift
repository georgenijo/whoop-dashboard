import SwiftUI
import XCTest
@testable import Coach

final class RunDetailTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    private func context(units: ActivityUnits = ActivityFixtures.units, dayStrain: Double? = nil,
                         records: ActivityPayload.Records? = ActivityFixtures.payload().records) -> RunDetailBuilder.Context {
        .init(units: units, locale: en, records: records, today: CalendarDay(key: ActivityFixtures.today),
              dayStrain: dayStrain)
    }

    // MARK: Zone assignment

    func testZoneAssignmentUsesTheWhoopScheme() {
        // Fractions of a 190 bpm max: 50, 60, 70, 80 and 90 percent start zones 1 to 5.
        XCTAssertEqual(HeartRateZones.zone(bpm: 60, maxHr: 190), 1, "Below half of max is still zone 1")
        XCTAssertEqual(HeartRateZones.zone(bpm: 100, maxHr: 190), 1)
        XCTAssertEqual(HeartRateZones.zone(bpm: 120, maxHr: 190), 2)
        XCTAssertEqual(HeartRateZones.zone(bpm: 140, maxHr: 190), 3)
        XCTAssertEqual(HeartRateZones.zone(bpm: 160, maxHr: 190), 4)
        XCTAssertEqual(HeartRateZones.zone(bpm: 175, maxHr: 190), 5)
        XCTAssertEqual(HeartRateZones.zone(bpm: 210, maxHr: 190), 5, "Above max stays zone 5")
        XCTAssertEqual(HeartRateZones.zone(bpm: 150, maxHr: 0), 1, "No max, no zones")
        XCTAssertEqual(HeartRateZones.zone(bpm: .nan, maxHr: 190), 1)
    }

    func testZoneRowsHighestFirstAndHideEmptyZones() throws {
        let garmin = RunDetailBuilder.zoneRows(try ActivityFixtures.workout())
        XCTAssertEqual(garmin.map(\.zone), [4, 3, 2, 1], "Zone 5 had no minutes")
        XCTAssertEqual(garmin.map(\.minutes), [13, 43, 23, 8])
        XCTAssertEqual(garmin.first?.label, "Zone 4")
        // Without Garmin the same rows come from Whoop's own zones.
        let whoop = RunDetailBuilder.zoneRows(try ActivityFixtures.workout(route: false, garmin: false))
        XCTAssertEqual(whoop.map(\.minutes), [13, 43, 23, 8])
    }

    // MARK: Splits

    func testMileSplitsComeFromLapsWhenTheLapsAreMiles() throws {
        let garmin = try XCTUnwrap(try ActivityFixtures.workout().garmin)
        let splits = RunSplits.make(laps: garmin.laps, series: garmin.series, unitMeters: ActivityUnits.metersPerMile)
        XCTAssertEqual(splits.map(\.seconds), ActivityFixtures.lapSeconds, "The short last lap is not a split")
        XCTAssertEqual(RunSplits.fastest(splits)?.index, 3)
        XCTAssertEqual(ActivityUnits.paceText(try XCTUnwrap(RunSplits.fastest(splits)).seconds), "13:15")
    }

    func testKilometreSplitsAreComputedFromTheSeriesWhenLapsAreMiles() throws {
        let garmin = try XCTUnwrap(try ActivityFixtures.workout().garmin)
        XCTAssertNil(RunSplits.fromLaps(try XCTUnwrap(garmin.laps), unitMeters: 1000), "Mile laps are not kilometre splits")
        let km = RunSplits.make(laps: garmin.laps, series: garmin.series, unitMeters: 1000)
        XCTAssertEqual(km.count, 8, "8,369 m holds eight full kilometres")
        // Constant 3 m/s is 333.3 s a kilometre.
        let steady = RunSplits.fromSeries(dist: (0..<400).map { Double($0) * 15 }, stepSec: 5, unitMeters: 1000)
        XCTAssertEqual(steady.count, 5)
        XCTAssertTrue(steady.allSatisfy { abs($0.seconds - 1000 / 3) < 0.01 })
        XCTAssertEqual(RunSplits.fromSeries(dist: [0, nil, 10], stepSec: 5, unitMeters: 1000), [])
    }

    func testLapsThatAreNotUnitLengthAreRejected() {
        func lap(_ i: Int, _ meters: Double) -> GarminWorkout.Lap {
            try! JSONDecoder().decode(GarminWorkout.Lap.self, from: Data(#"{"index":\#(i),"duration_sec":300,"distance_m":\#(meters)}"#.utf8))
        }
        XCTAssertNil(RunSplits.fromLaps([lap(1, 1000), lap(2, 1609)], unitMeters: ActivityUnits.metersPerMile))
        XCTAssertNil(RunSplits.fromLaps([lap(1, 1609), lap(2, 2500)], unitMeters: ActivityUnits.metersPerMile),
                     "A last lap longer than a mile isn't a partial")
        XCTAssertEqual(RunSplits.fromLaps([lap(1, 1609.344), lap(2, 600)], unitMeters: ActivityUnits.metersPerMile)?.count, 1)
        XCTAssertNil(RunSplits.fromLaps([], unitMeters: 1000))
    }

    // MARK: Whoop against Garmin

    func testHeartRateNoteNamesBothSourcesWhenTheyDisagree() {
        let disagree = RunDetailBuilder.heartRate(garmin: 141, whoop: 158)
        XCTAssertEqual(disagree?.value, 141)
        XCTAssertEqual(disagree?.note, "Whoop read 158")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: 143)?.note, "Garmin and Whoop agree")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: 144)?.note, "Whoop read 144", "Three bpm is a disagreement")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: nil)?.note, "Garmin")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: nil, whoop: 150)?.note, "Whoop")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: nil, whoop: 150)?.value, 150)
        XCTAssertNil(RunDetailBuilder.heartRate(garmin: nil, whoop: nil))
    }

    // MARK: The page

    func testRunWithGarminAndARoute() throws {
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(), context: context(dayStrain: 17.6))
        XCTAssertEqual(model.title, "Run")
        XCTAssertEqual(model.dateLine, "Sunday, December 6")
        XCTAssertEqual(model.hero.figure, "5.20")
        XCTAssertEqual(model.hero.unit, "mi")
        XCTAssertEqual(model.hero.lead, "In 1 h 11 min.")
        XCTAssertEqual(model.hero.rest, "It made last week your biggest running week this year.")
        XCTAssertEqual(model.hero.quiet, "Sunday at 9:40 in the morning.")
        XCTAssertEqual(model.rows.map(\.label), ["Average pace", "Average heart rate", "Strain"])
        XCTAssertEqual(model.rows[0].figure, "13:57")
        XCTAssertEqual(model.rows[0].unit, "/mi")
        XCTAssertEqual(model.rows[0].note, "Fastest mile 13:15")
        XCTAssertEqual(model.rows[1].figure, "141")
        XCTAssertEqual(model.rows[1].note, "Whoop read 158")
        XCTAssertEqual(model.rows[2].figure, "16.4")
        XCTAssertEqual(model.rows[2].note, "Whoop, on a 17.6 day")
        XCTAssertEqual(model.climbLabel, "Climbed 233 ft")
        XCTAssertEqual(model.averageHrLabel, "Average 141 bpm, Garmin")
        XCTAssertTrue(model.hasRoute)
        XCTAssertEqual(model.beads.map(\.index), [1, 2, 3, 4, 5])
        XCTAssertEqual(model.splitPaceLabels, ["14:02", "13:38", "13:15", "13:46", "14:21"])
        XCTAssertEqual(model.splitEdges.count, 5, "One tick per full mile; the finish has none")
        XCTAssertLessThan(try XCTUnwrap(model.splitEdges.last), 1)
        XCTAssertEqual(model.splitEdges[0], 1609.344 / 8369, accuracy: 1e-9)
        XCTAssertTrue(model.coachPrompt.contains("Sunday, December 6"))
        XCTAssertEqual(model.askCoachTitle, "Ask Coach about this run")
    }

    func testKilometresReadInKilometres() throws {
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(), context: context(units: ActivityFixtures.kmUnits))
        XCTAssertEqual(model.hero.figure, "8.37")
        XCTAssertEqual(model.hero.unit, "km")
        XCTAssertEqual(model.rows[0].figure, "8:40")
        XCTAssertEqual(model.rows[0].unit, "/km")
        XCTAssertEqual(model.rows[0].note?.hasPrefix("Fastest km "), true)
        XCTAssertEqual(model.climbLabel, "Climbed 71 m")
    }

    func testTheLongestRunHasItsOwnSentence() throws {
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(id: "run-long", distanceM: 10_940),
                                           context: context())
        XCTAssertEqual(model.hero.lead, "Your longest run yet.")
        XCTAssertEqual(model.hero.rest, "1.8 mi farther than your previous longest, in 1 h 11 min.")
    }

    func testRunWithoutGarminOrRouteLeadsWithTheDistance() throws {
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(route: false, garmin: false), context: context())
        XCTAssertFalse(model.hasRoute)
        XCTAssertTrue(model.segments.isEmpty)
        XCTAssertTrue(model.beads.isEmpty)
        XCTAssertEqual(model.hero.figure, "5.20")
        XCTAssertEqual(model.hero.lead, "In 1 h 11 min.")
        // Pace falls back to Whoop's duration over the distance.
        XCTAssertEqual(model.rows[0].figure, "13:39")
        XCTAssertNil(model.rows[0].note, "No splits without a Garmin series")
        XCTAssertEqual(model.rows[1].figure, "158")
        XCTAssertEqual(model.rows[1].note, "Whoop")
        XCTAssertNil(model.climbLabel)
        // Nothing to draw above the rows, so the page carries one more real figure.
        XCTAssertEqual(model.rows.map(\.label), ["Average pace", "Average heart rate", "Strain", "Energy"])
        XCTAssertEqual(model.rows[3].figure, "574")
        XCTAssertEqual(model.rows[3].unit, "kcal")
        XCTAssertEqual(model.rows[3].note, "Whoop")
    }

    func testARunWithARouteKeepsItsThreeRows() throws {
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(), context: context(dayStrain: 17.6))
        XCTAssertFalse(model.rows.contains { $0.id == "energy" })
    }

    func testEnergyRowNeedsRealEnergy() {
        XCTAssertNil(RunDetailBuilder.energyRow(kilojoule: nil))
        XCTAssertNil(RunDetailBuilder.energyRow(kilojoule: 0))
        XCTAssertEqual(RunDetailBuilder.energyRow(kilojoule: 8_368)?.figure, "2,000")
    }

    func testPortraitHeroGrowsForShortFigures() {
        XCTAssertEqual(RunDetailScreen.portraitHeroSize(figure: "1.2"), 168)
        XCTAssertEqual(RunDetailScreen.portraitHeroSize(figure: "45"), 168)
        XCTAssertEqual(RunDetailScreen.portraitHeroSize(figure: "5.20"), 144)
        XCTAssertEqual(RunDetailScreen.portraitHeroSize(figure: "12.40"), 112)
    }

    func testAWorkoutWithoutDistanceLeadsWithTheDuration() throws {
        let model = RunDetailBuilder.build(
            try ActivityFixtures.workout(route: false, garmin: false, sport: "soccer", id: "soc-a", distanceM: nil),
            context: context())
        XCTAssertEqual(model.title, "Soccer")
        XCTAssertEqual(model.askCoachTitle, "Ask Coach about this session")
        XCTAssertEqual(model.hero.figure, "1.2")
        XCTAssertEqual(model.hero.unit, "h")
        XCTAssertEqual(model.hero.lead, "1 h 11 min of soccer.")
        XCTAssertFalse(model.rows.contains { $0.id == "pace" })
    }

    func testTimeOfDayPhrase() throws {
        let sunday = CalendarDay(key: "2026-12-06")
        XCTAssertEqual(RunDetailBuilder.timeOfDayPhrase("2026-12-06T14:50:00", day: sunday, locale: en), "Sunday at 2:50 in the afternoon.")
        XCTAssertEqual(RunDetailBuilder.timeOfDayPhrase("2026-12-06 07:05:00", day: sunday, locale: en), "Sunday at 7:05 in the morning.")
        XCTAssertEqual(RunDetailBuilder.timeOfDayPhrase("2026-12-06T18:45:00", day: sunday, locale: en), "Sunday at 6:45 in the evening.")
        XCTAssertEqual(RunDetailBuilder.timeOfDayPhrase("2026-12-06T00:30:00", day: sunday, locale: en), "Sunday at 12:30 at night.")
        XCTAssertNil(RunDetailBuilder.timeOfDayPhrase(nil, day: sunday, locale: en))
        XCTAssertNil(RunDetailBuilder.timeOfDayPhrase("garbage", day: sunday, locale: en))
    }

    // MARK: Route projection

    private let rectangle: [RoutePoint] = [
        .init(lat: 0.50, lon: -150.02), .init(lat: 0.51, lon: -150.02),
        .init(lat: 0.51, lon: -150.00), .init(lat: 0.50, lon: -150.00),
    ]

    func testProjectionFitsTheRouteInsideTheInsetsNorthUp() throws {
        let viewport = CGSize(width: 400, height: 300)
        let insets = PlateInsets(top: 80, leading: 20, bottom: 10, trailing: 20)
        let projection = try XCTUnwrap(RouteProjection.fit(points: rectangle, viewport: viewport, insets: insets))
        let projected = rectangle.map(projection.project)
        // The route is twice as wide as it is tall, so the width fills the free area exactly.
        XCTAssertEqual(projected.map(\.x).min() ?? 0, 20, accuracy: 0.5)
        XCTAssertEqual(projected.map(\.x).max() ?? 0, 380, accuracy: 0.5)
        // And the height is centred in the free area (80 to 290).
        XCTAssertEqual(projected.map(\.y).min() ?? 0, 95, accuracy: 0.5)
        XCTAssertEqual(projected.map(\.y).max() ?? 0, 275, accuracy: 0.5)
        // North is up.
        XCTAssertLessThan(projection.project(rectangle[1]).y, projection.project(rectangle[0]).y)
        // West is left.
        XCTAssertLessThan(projection.project(rectangle[0]).x, projection.project(rectangle[3]).x)
        // The camera covers the whole viewport.
        XCTAssertEqual(projection.latitudeDelta * projection.pointsPerDegree, 300, accuracy: 1e-6)
    }

    func testFittedHeightLeavesNoMarginAboveOrBelowTheRoute() throws {
        // Twice as wide as tall: 360 across stands 180 tall.
        let height = RouteProjection.fittedHeight(points: rectangle, width: 360, maxHeight: 400)
        XCTAssertEqual(height, 180, accuracy: 0.5)
        let viewport = CGSize(width: 360, height: height)
        let projection = try XCTUnwrap(RouteProjection.fit(points: rectangle, viewport: viewport, insets: PlateInsets()))
        let ys = rectangle.map(projection.project).map(\.y)
        XCTAssertEqual(ys.min() ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(ys.max() ?? -1, height, accuracy: 0.5)
        // A tall allowance never makes it taller than the route is; a short one caps it.
        XCTAssertEqual(RouteProjection.fittedHeight(points: rectangle, width: 360, maxHeight: 120), 120)
        // A flat line still gets a floor, so the plate keeps some body.
        let flat = [RoutePoint(lat: 40, lon: -75), RoutePoint(lat: 40, lon: -74.9)]
        XCTAssertEqual(RouteProjection.fittedHeight(points: flat, width: 360, maxHeight: 400), 140)
    }

    func testFoldedPlateIsTightAroundTheRoute() {
        let fit: CGFloat = 220
        let height = RoutePlateLayout.foldedPlateHeight(routeFit: fit)
        // 24 above the route, 28 from it to the heart-rate chart, then the chart and the rulers.
        XCTAssertEqual(RoutePlateLayout.foldedRouteTop, 24)
        XCTAssertEqual(RoutePlateLayout.foldedRouteBottom + RoutePlateLayout.routeGap, 28)
        XCTAssertEqual(height, 24 + fit + 28 + 95 + 36 + RoutePlateLayout.elevationBand + RoutePlateLayout.rulerHeight)
    }

    func testProjectionKeepsAHighLatitudeRouteTrueToShape() throws {
        // At 60 degrees north a degree of longitude is half as wide as a degree of latitude.
        let route = [RoutePoint(lat: 60.00, lon: 10.00), RoutePoint(lat: 60.02, lon: 10.00),
                     RoutePoint(lat: 60.02, lon: 10.04), RoutePoint(lat: 60.00, lon: 10.04)]
        let projection = try XCTUnwrap(RouteProjection.fit(points: route, viewport: CGSize(width: 200, height: 200),
                                                           insets: PlateInsets()))
        let pts = route.map(projection.project)
        let width = (pts.map(\.x).max() ?? 0) - (pts.map(\.x).min() ?? 0)
        let height = (pts.map(\.y).max() ?? 0) - (pts.map(\.y).min() ?? 0)
        XCTAssertEqual(width, height, accuracy: 1, "0.04 degrees of longitude is as wide as 0.02 of latitude")
    }

    func testProjectionHandlesAPointAndAnEmptyViewport() {
        XCTAssertNotNil(RouteProjection.fit(points: [rectangle[0]], viewport: CGSize(width: 100, height: 100), insets: PlateInsets()))
        XCTAssertNil(RouteProjection.fit(points: [], viewport: CGSize(width: 100, height: 100), insets: PlateInsets()))
        XCTAssertNil(RouteProjection.fit(points: rectangle, viewport: .zero, insets: PlateInsets()))
    }

    func testRoutePointsAreCleanedAndDecimated() {
        let cleaned = RouteGeometry.points([[0.5, -150], [95, 0], [0.5], [.nan, 1], [0.6, -150.1]])
        XCTAssertEqual(cleaned, [RoutePoint(lat: 0.5, lon: -150), RoutePoint(lat: 0.6, lon: -150.1)])
        let many = RouteGeometry.points(ActivityFixtures.loopRoute(count: 1200))
        let thin = RouteGeometry.decimate(many, maxCount: 300)
        XCTAssertEqual(thin.count, 300)
        XCTAssertEqual(thin.first, many.first)
        XCTAssertEqual(thin.last, many.last)
        XCTAssertEqual(RouteGeometry.decimate(many, maxCount: 5000).count, 1200)
    }

    func testBeadsAndSegments() throws {
        let points = RouteGeometry.points(ActivityFixtures.loopRoute())
        let beads = RouteGeometry.beads(points: points, totalMeters: 8369, unitMeters: ActivityUnits.metersPerMile)
        XCTAssertEqual(beads.map(\.index), [1, 2, 3, 4, 5])
        let cumulative = RouteGeometry.cumulative(points)
        XCTAssertEqual(cumulative.first, 0)
        XCTAssertGreaterThan(try XCTUnwrap(cumulative.last), 5_000)
        XCTAssertEqual(RouteGeometry.point(atFraction: 0, points: points, cumulative: cumulative), points.first)
        let end = try XCTUnwrap(RouteGeometry.point(atFraction: 1, points: points, cumulative: cumulative))
        XCTAssertEqual(end.lat, try XCTUnwrap(points.last).lat, accuracy: 1e-9)
        XCTAssertTrue(RouteGeometry.beads(points: points, totalMeters: 800, unitMeters: ActivityUnits.metersPerMile).isEmpty)

        // Three stretches of zones, joined end to end.
        let segments = RouteGeometry.segments(points: points) { $0 < 0.3 ? 2 : ($0 < 0.7 ? 3 : 4) }
        XCTAssertEqual(segments.map(\.zone), [2, 3, 4])
        for (a, b) in zip(segments, segments.dropFirst()) { XCTAssertEqual(a.points.last, b.points.first) }
        XCTAssertEqual(segments.first?.points.first, points.first)
        XCTAssertEqual(segments.last?.points.last, points.last)
        XCTAssertEqual(segments.reduce(0) { $0 + $1.points.count }, points.count + 2, "Each join repeats one point")
    }

    func testProfileLaysTheSeriesAlongTheDistance() throws {
        let garmin = try XCTUnwrap(try ActivityFixtures.workout().garmin)
        let profile = RunProfile.make(series: garmin.series, whoop: nil)
        XCTAssertFalse(profile.heartRate.isEmpty)
        XCTAssertLessThanOrEqual(profile.heartRate.count, RunProfile.maxSamples)
        XCTAssertEqual(profile.heartRate.first?.x ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(profile.heartRate.last?.x ?? 0, 1, accuracy: 0.01)
        XCTAssertTrue(zip(profile.heartRate, profile.heartRate.dropFirst()).allSatisfy { $0.x <= $1.x })
        XCTAssertFalse(profile.altitude.isEmpty)
        XCTAssertNotNil(profile.heartRate(atFraction: 0.5))
        XCTAssertNil(RunProfile.make(series: nil, whoop: nil).heartRate(atFraction: 0.5))
        // With no distance channel the x axis is by sample.
        XCTAssertEqual(RunProfile.xPositions(count: 3, dist: nil), [0, 0.5, 1])
    }
    // MARK: Ground of a session with no heart-rate series

    func testRunWithoutASeriesStandsOnTheTwelveWeekDistance() throws {
        let payload = ActivityFixtures.payload()
        var ctx = context()
        ctx.weeks = payload.weeks
        ctx.runDistanceByWeek = payload.runDistanceByWeek
        let model = RunDetailBuilder.build(try ActivityFixtures.workout(route: false, garmin: false), context: ctx)
        let ground = try XCTUnwrap(model.weekGround)
        XCTAssertEqual(ground.samples.count, 12)
        XCTAssertEqual(ground.days, 12)
        XCTAssertTrue(ground.isRun)
        XCTAssertEqual(ground.markUnit, 10, "Dec 6 is in the week of Nov 30, the eleventh of twelve")
        XCTAssertEqual(ground.samples[10].value, 26389)
        XCTAssertEqual(ground.startLabel, "Sep 21")
        XCTAssertEqual(ground.endLabel, "This week")
        XCTAssertTrue(ground.partialLast)
    }

    func testAnotherSportStandsOnItsMinutesAndAGarminSeriesNeedsNoGround() throws {
        let payload = ActivityFixtures.payload()
        var ctx = context()
        ctx.weeks = payload.weeks
        ctx.runDistanceByWeek = payload.runDistanceByWeek
        let soccer = RunDetailBuilder.build(try ActivityFixtures.workout(route: false, garmin: false, sport: "soccer"),
                                            context: ctx)
        let ground = try XCTUnwrap(soccer.weekGround)
        XCTAssertFalse(ground.isRun)
        XCTAssertEqual(ground.samples.count, 12)
        XCTAssertEqual(ground.samples[10].value, 63, "The week of Nov 30 has one 1 h 03 min game")
        XCTAssertEqual(ground.markUnit, 10)
        XCTAssertNil(RunDetailBuilder.build(try ActivityFixtures.workout(), context: ctx).weekGround,
                     "Garmin's heart-rate curve is the ground")
        XCTAssertNil(RunDetailBuilder.build(try ActivityFixtures.workout(route: false, garmin: false), context: context()).weekGround,
                     "Nothing loaded, nothing to stand on")
    }

    func testStrainDayNoteTakesTheRightArticle() {
        XCTAssertEqual(RunDetailBuilder.strainDayNote(17.6), "Whoop, on a 17.6 day")
        XCTAssertEqual(RunDetailBuilder.strainDayNote(8.2), "Whoop, on an 8.2 day")
        XCTAssertEqual(RunDetailBuilder.strainDayNote(11.0), "Whoop, on an 11.0 day")
        XCTAssertEqual(RunDetailBuilder.strainDayNote(18.4), "Whoop, on an 18.4 day")
        XCTAssertEqual(RunDetailBuilder.strainDayNote(1.8), "Whoop, on a 1.8 day")
    }

    func testShortNotesNameTheSource() {
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: 143)?.note, "Garmin and Whoop agree")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: nil)?.note, "Garmin")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: nil, whoop: 150)?.note, "Whoop")
        XCTAssertEqual(RunDetailBuilder.heartRate(garmin: 141, whoop: 158)?.note, "Whoop read 158")
    }

    func testSplitEdgesStopBeforeTheFinish() throws {
        XCTAssertEqual(RunDetailBuilder.splitEdges(count: 2, meters: 4000, unitMeters: 1609.344).count, 2)
        XCTAssertEqual(RunDetailBuilder.splitEdges(count: 0, meters: 4000, unitMeters: 1609.344), [])
        let edges = RunDetailBuilder.splitEdges(count: 5, meters: 8369, unitMeters: 1609.344)
        XCTAssertEqual(edges.count, 5, "One tick per full mile")
        XCTAssertLessThan(try XCTUnwrap(edges.last), 1, "None at the finish")
    }

    // MARK: Folded fit

    func testFoldedFitCountsTheRowsThatEndAboveTheGround() {
        let pane = PaneGeometry.resolve(size: CGSize(width: 458, height: 667), isRegular: false)
        let rows = Array(repeating: FoldedFit.Row(label: "Run, 5.20 mi", note: "1 h 11 min, strain 16.4"), count: 8)
        let one = FoldedFit.height(of: rows[0], textWidth: pane.leftWidth - pane.figureColumn, minHeight: pane.rowMinHeight)
        XCTAssertGreaterThanOrEqual(one, pane.rowMinHeight)
        XCTAssertEqual(FoldedFit.count(rows: rows, top: 100, bottom: 100 + one * 3 + 1, pane: pane), 3)
        XCTAssertEqual(FoldedFit.count(rows: rows, top: 100, bottom: 100 + one * 3 - 1, pane: pane), 2)
        XCTAssertEqual(FoldedFit.count(rows: rows, top: 100, bottom: 90, pane: pane), 0)
        XCTAssertEqual(FoldedFit.count(rows: rows, top: 0, bottom: 10_000, pane: pane), 8)
    }

    func testAWrappingLabelTakesMoreRoomThanAShortOne() {
        let short = FoldedFit.Row(label: "Walk")
        let long = FoldedFit.Row(label: "Longest run yet, and then a great many more words than one line holds", note: nil)
        XCTAssertGreaterThan(FoldedFit.height(of: long, textWidth: 200, minHeight: 58),
                             FoldedFit.height(of: short, textWidth: 200, minHeight: 58))
    }

    // MARK: Average label spot

    func testTheAverageLabelMovesOffTheHeartRateLine() {
        // A line that runs through the leading corner above the rule.
        let line = (0..<40).map { CGPoint(x: 32 + CGFloat($0) * 4, y: 480) }
        let rule: CGFloat = 500
        let spot = HeartRateGround.labelSpot(size: CGSize(width: 183, height: 18), line: line, ruleY: rule,
                                             textLeading: 32, textTrailing: 431)
        XCTAssertTrue(spot.trailing, "The line holds the leading corner, so the label goes to the other side")
        XCTAssertEqual(spot.y, rule - 22)
        // A line across the whole width above the rule pushes the label under it.
        let across = (0..<100).map { CGPoint(x: 32 + CGFloat($0) * 4, y: 480) }
        let below = HeartRateGround.labelSpot(size: CGSize(width: 183, height: 18), line: across, ruleY: rule,
                                              textLeading: 32, textTrailing: 431)
        XCTAssertEqual(below.y, rule + 4)
        // With nothing in the way the label stays above the rule at the leading edge.
        let clear = HeartRateGround.labelSpot(size: CGSize(width: 183, height: 18), line: [], ruleY: rule,
                                              textLeading: 32, textTrailing: 431)
        XCTAssertFalse(clear.trailing)
        XCTAssertEqual(clear.y, rule - 22)
    }

    func testTheAverageLabelSeesTheLineBetweenTwoReadings() {
        // Two readings far apart: the segment between them runs through the
        // leading corner above the rule, though neither reading is inside it.
        let line = [CGPoint(x: 0, y: 470), CGPoint(x: 240, y: 500), CGPoint(x: 431, y: 560)]
        XCTAssertEqual(HeartRateGround.lineExtent(line, from: 26, to: 220)?.lowerBound ?? 0, 473.25, accuracy: 0.01)
        let spot = HeartRateGround.labelSpot(size: CGSize(width: 183, height: 18), line: line, ruleY: 500,
                                             textLeading: 32, textTrailing: 431)
        XCTAssertFalse(spot.trailing == false && spot.y == 478, "the leading corner above the rule is crossed")
    }

    func testTheAverageLabelLeavesTheRuleWhenTheLineCrossesEveryCorner() {
        // A line that swings through the rule across the whole width.
        let line = (0...100).map { i -> CGPoint in
            let x = 32 + CGFloat(i) * 4
            return CGPoint(x: x, y: 500 + 45 * sin(CGFloat(i) / 8))
        }
        let rule: CGFloat = 500
        // At the default size and at a large accessibility size: the label is
        // tried at the size it is drawn in, not at an estimate.
        for textSize in [DynamicTypeSize.large, .accessibility3] {
            let size = LandformShape.chartLabelSize("Average 138 bpm, Whoop", textSize)
            let spot = HeartRateGround.labelSpot(size: size, line: line, ruleY: rule, textLeading: 32,
                                                 textTrailing: 431, limits: 380 ... 640)
            XCTAssertEqual(spot.width, min(size.width, 399))
            let x0 = spot.trailing ? 431 - spot.width : 32
            let extent = try? XCTUnwrap(HeartRateGround.lineExtent(line, from: x0, to: x0 + spot.width))
            let rect = spot.y ... spot.y + size.height
            XCTAssertFalse(rect.overlaps(extent ?? 0 ... 0), "the line passes clear of the label at \(textSize)")
            XCTAssertFalse(rect.contains(rule), "and the label is not on the dotted rule")
            XCTAssertGreaterThanOrEqual(spot.y, 380)
            XCTAssertLessThanOrEqual(spot.y + size.height, 640)
        }
        XCTAssertGreaterThan(LandformShape.chartLabelSize("Average 138 bpm, Whoop", .accessibility3).height,
                             LandformShape.chartLabelSize("Average 138 bpm, Whoop", .large).height)
    }
}
