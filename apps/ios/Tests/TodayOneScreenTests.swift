import SwiftUI
import XCTest
@testable import Coach

/// The folded Today page that fits one screen: how the ground gives up height,
/// and the words of the figure grid. Synthetic data only.
final class TodayOneScreenTests: XCTestCase {
    private var ctx: TodayCopyContext {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar)
    }

    private func date(_ key: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)!
    }

    private let now = Date(timeIntervalSince1970: 1_796_644_800)   // 2026-12-07 12:00 UTC

    private func facts(_ edit: (inout TodayFacts) -> Void = { _ in }) -> TodayFacts {
        var f = TodayFacts(
            score: 52, scoreDate: date("2026-12-07"), isFallback: false, recoveryAverage: 61,
            sleepHours: 8.5, sleepNeedHours: 9.3,
            hrv: 41, hrvChange: 4, hrvAverage: 38, rhr: 58, rhrChange: -5, rhrAverage: 59,
            strain: 17.2, strainDay: date("2026-12-06"), hardest: .since(date("2026-03-09")), hasBrief: true,
            stepsToday: 812, stepsYesterday: 1465,
            yesterdayWorkouts: [], yesterday: date("2026-12-06"))
        edit(&f)
        return f
    }

    // MARK: The ground gives up height

    private let cover = PaneGeometry.resolve(size: CGSize(width: 386, height: 667), isRegular: false)

    private func ground(_ bottom: CGFloat, pane: PaneGeometry? = nil, label: Bool = true) -> TodayScreen.FoldedGround {
        TodayScreen.foldedGround(contentBottom: bottom, pane: pane ?? cover, averageLabel: label, dynamicTypeSize: .large)
    }

    func testTheCoverKeepsItsFullGroundWhenTheContentEndsHigh() {
        let base = LandformShape.Layout.pane(cover, frame: cover.size)
        XCTAssertEqual(base.band, 155)
        XCTAssertEqual(base.floor, 69)
        let g = ground(473)
        XCTAssertEqual(g.band, 155)
        XCTAssertEqual(g.windowBottom, 667 - 155 - LandformShape.Layout.averageLabelRise(.large) - 12, accuracy: 0.01)
        XCTAssertFalse(g.overflows)
    }

    func testTheGroundShrinksToTheContent() {
        let rise = LandformShape.Layout.averageLabelRise(.large)
        let g = ground(519)
        XCTAssertEqual(g.band, 667 - 519 - rise - 12, accuracy: 0.01)
        XCTAssertLessThan(g.band, 155)
        // The window ends exactly where the content does, so nothing scrolls.
        XCTAssertEqual(g.windowBottom, 519, accuracy: 0.01)
        XCTAssertFalse(g.overflows)
    }

    func testTheGroundStopsGivingUpHeightAtItsMinimumReliefThenTheColumnScrolls() {
        let floor = LandformShape.Layout.pane(cover, frame: cover.size).floor
        let g = ground(560)
        XCTAssertEqual(g.band, floor + TodayScreen.foldedMinimumRelief)
        XCTAssertEqual(g.windowBottom, 667 - g.band - LandformShape.Layout.averageLabelRise(.large) - 12, accuracy: 0.01)
        XCTAssertTrue(g.overflows)
        XCTAssertLessThan(g.windowBottom, 560)
    }

    func testWithoutAnAverageLabelTheGroundNeedsNoRoomForIt() {
        let g = ground(473, label: false)
        XCTAssertEqual(g.band, 155)
        XCTAssertEqual(g.windowBottom, 667 - 155 - 12, accuracy: 0.01)
        XCTAssertFalse(g.overflows)
        // The room the label would have taken goes to the content.
        XCTAssertGreaterThan(ground(600, label: false).windowBottom, ground(600, label: true).windowBottom)
        XCTAssertFalse(ground(519, label: false).overflows)
        XCTAssertEqual(ground(519, label: false).band, 667 - 519 - 12, accuracy: 0.01)
    }

    // MARK: A range's reading

    func testTheCapsuleStepsAwayUnderAFingerOnlyWhereARangesReadingLacksRoom() {
        let clearance = Landform.rangeReadingClearance(.large)
        // The reading is taller than the room the page keeps over its ridge.
        XCTAssertGreaterThan(clearance, LandformShape.Layout.averageLabelRise(.large) + TodayScreen.foldedGroundGap)
        func cedes(_ contentBottom: CGFloat, range: Bool = true) -> Bool {
            TodayScreen.foldedActionsCede(range: range, fit: ground(contentBottom), contentBottom: contentBottom,
                                          pane: cover, clearance: clearance)
        }
        // A short page leaves the ground whole and the reading its height: nothing moves.
        XCTAssertFalse(cedes(400))
        // The ground has given up height to the column, which now ends just over the ridge.
        XCTAssertTrue(cedes(519))
        // A column that scrolls ends at its window, as near the ridge.
        XCTAssertTrue(cedes(600))
        // One landform's reading is a single line: its page keeps the capsule.
        XCTAssertFalse(cedes(519, range: false))
    }

    func testAnIPhonePaneLiftsTheBandAndTheMinimumWithIt() {
        var pane = PaneGeometry.resolve(size: CGSize(width: 402, height: 812), isRegular: false)
        pane.bottomBar = 83
        let base = LandformShape.Layout.pane(pane, frame: pane.size)
        XCTAssertEqual(base.band, 155 + 62)
        XCTAssertEqual(base.floor, 69 + 62)
        let high = ground(500, pane: pane)
        XCTAssertEqual(high.band, base.band)
        XCTAssertFalse(high.overflows)
        let low = ground(700, pane: pane)
        XCTAssertEqual(low.band, base.floor + TodayScreen.foldedMinimumRelief)
        XCTAssertTrue(low.overflows)
    }

    // MARK: Hero

    func testHeroWithoutDriversDropsTheDriversSentenceAndSetsTheShortComparison() {
        let hero = TodayCopy.hero(facts { $0.yesterdayWorkouts = [] }, context: ctx, drivers: false)
        XCTAssertEqual(hero.lead, "Moderate recovery.")
        XCTAssertNil(hero.rest)
        XCTAssertEqual(hero.quiet, "9 below your average.")
        let full = TodayCopy.hero(facts(), context: ctx)
        XCTAssertNotNil(full.rest)
        XCTAssertEqual(full.quiet, "9 below your 30-day average.")
    }

    func testACalculatedScoreDropsItsDriversAndKeepsItsNote() {
        let hero = TodayCopy.hero(facts { $0.scoreNote = "Calculated by Coach from Garmin." }, context: ctx, drivers: false)
        XCTAssertEqual(hero.lead, "Moderate recovery.")
        XCTAssertNil(hero.rest)
        XCTAssertEqual(hero.note, "Calculated by Coach from Garmin.")
    }

    func testHeroWithoutDriversKeepsTheRestsThatCarryMeaning() {
        let fallback = TodayCopy.hero(facts { $0.isFallback = true; $0.scoreDate = date("2026-12-06") }, context: ctx, drivers: false)
        XCTAssertEqual(fallback.lead, "Today’s reading hasn’t arrived.")
        XCTAssertEqual(fallback.rest, "This is Sunday’s: moderate recovery.")
        let none = TodayCopy.hero(facts { $0.score = nil }, context: ctx, drivers: false)
        XCTAssertEqual(none.rest, "Recovery appears once Whoop has scored a night of sleep.")
        let vitals = TodayCopy.hero(TodayFacts(score: nil, hrv: 48, rhr: 55, vitalsHero: true), context: ctx, drivers: false)
        XCTAssertNotNil(vitals.rest)
        XCTAssertEqual(vitals.lead, "HRV 48 ms.")
    }

    func testShortComparison() {
        XCTAssertEqual(TodayCopy.comparison(score: 70, average: 59, context: ctx, short: true), "11 above your average.")
        XCTAssertEqual(TodayCopy.comparison(score: 50, average: 59, context: ctx, short: true), "9 below your average.")
        XCTAssertEqual(TodayCopy.comparison(score: 59.4, average: 59, context: ctx, short: true), "In line with your average.")
        XCTAssertNil(TodayCopy.comparison(score: 50, average: nil, context: ctx, short: true))
        XCTAssertEqual(TodayCopy.comparison(score: 50, average: 59, context: ctx), "9 below your 30-day average.")
    }

    // MARK: Cells

    func testSleepCell() {
        let cell = TodayCopy.sleepCell(facts(), context: ctx)
        XCTAssertEqual(cell.figure, .value("8.5", unit: "h"))
        XCTAssertEqual(cell.label, "Sleep")
        XCTAssertEqual(cell.note, "Need 9.3 h")
        XCTAssertEqual(cell.accessibilityLabel, "Sleep, 8.5 hours, Need 9.3 h")
        XCTAssertEqual(TodayCopy.sleepCell(facts { $0.sleepNeedHours = nil }, context: ctx).note, "Last night")
        let missing = TodayCopy.sleepCell(facts { $0.sleepHours = nil }, context: ctx)
        XCTAssertEqual(missing.figure, .value("—"))
        XCTAssertEqual(missing.note, "Not recorded")
        XCTAssertEqual(missing.accessibilityLabel, "Sleep, Not recorded")
    }

    func testVitalCellsNameTheChangeThenTheAverage() {
        let hrv = TodayCopy.hrvCell(facts(), context: ctx)
        XCTAssertEqual(hrv.label, "HRV")
        XCTAssertEqual(hrv.figure, .value("41", unit: "ms"))
        XCTAssertEqual(hrv.note, "Up 4")
        let rhr = TodayCopy.rhrCell(facts(), context: ctx)
        XCTAssertEqual(rhr.label, "Resting HR")
        XCTAssertEqual(rhr.figure, .value("58", unit: "bpm"))
        XCTAssertEqual(rhr.note, "Down 5")
        // A change that rounds to nothing falls back to the average.
        XCTAssertEqual(TodayCopy.hrvCell(facts { $0.hrvChange = 0.4 }, context: ctx).note, "Avg 38")
        XCTAssertEqual(TodayCopy.hrvCell(facts { $0.hrvChange = nil }, context: ctx).note, "Avg 38")
        XCTAssertEqual(TodayCopy.hrvCell(facts { $0.hrvChange = 0.5 }, context: ctx).note, "Up 1")
        XCTAssertNil(TodayCopy.hrvCell(facts { $0.hrvChange = nil; $0.hrvAverage = nil }, context: ctx).note)
        let missing = TodayCopy.rhrCell(facts { $0.rhr = nil }, context: ctx)
        XCTAssertEqual(missing.figure, .value("—"))
        XCTAssertEqual(missing.note, "No reading")
        XCTAssertEqual(missing.accessibilityLabel, "Resting HR, No reading")
    }

    func testStrainCell() {
        let hardest = TodayCopy.strainCell(facts(), now: now, context: ctx)
        XCTAssertEqual(hardest.figure, .value("17.2"))
        XCTAssertEqual(hardest.label, "Strain")
        XCTAssertEqual(hardest.note, "Most since Mar 9")
        // Another year says the month and year, so it stays one line.
        XCTAssertEqual(TodayCopy.strainCell(facts { $0.hardest = .since(date("2025-03-09")) }, now: now, context: ctx).note, "Most since Mar 2025")
        // The row's longer copy is unchanged.
        XCTAssertEqual(TodayCopy.hardestNote(facts(), now: now, context: ctx), "Hardest day since Mar 9")
        XCTAssertEqual(TodayCopy.strainCell(facts { $0.hardest = .record }, now: now, context: ctx).note, "Most on record")
        // Under two weeks: only the weekday.
        XCTAssertEqual(TodayCopy.strainCell(facts { $0.hardest = .since(date("2026-12-01")) }, now: now, context: ctx).note, "Sunday")
        XCTAssertEqual(TodayCopy.strainCell(facts { $0.hardest = .unknown }, now: now, context: ctx).note, "Sunday")
        XCTAssertEqual(TodayCopy.strainCell(facts { $0.hardest = .unknown; $0.strainDay = nil }, now: now, context: ctx).note, "Yesterday")
        let missing = TodayCopy.strainCell(facts { $0.strain = nil }, now: now, context: ctx)
        XCTAssertEqual(missing.figure, .value("—"))
        XCTAssertEqual(missing.note, "Sunday")
        let plain = TodayCopy.strainCell(facts { $0.hasBrief = false }, now: now, context: ctx)
        XCTAssertEqual(plain.label, "Strain")
        XCTAssertNil(plain.note)
    }

    func testStepsCell() {
        let cell = TodayCopy.stepsCell(facts(), context: ctx)
        XCTAssertEqual(cell.figure, .value("812"))
        XCTAssertEqual(cell.label, "Steps")
        XCTAssertEqual(cell.note, "1,465 yesterday")
        XCTAssertNil(TodayCopy.stepsCell(facts { $0.stepsYesterday = nil }, context: ctx).note)
        XCTAssertNil(TodayCopy.stepsCell(facts { $0.hasBrief = false }, context: ctx).note)
    }

    // MARK: Calories

    private func fuelDay(target: Double?, eaten: Double, meals: Bool = true) throws -> FuelDay {
        let targetJSON = target.map {
            #"{"kcal":\#($0),"base_kcal":\#($0),"workout_kcal":0,"workouts":[],"protein_g":130,"carbs_g":300,"fat_g":65}"#
        } ?? "null"
        let mealJSON = meals ? #"""
        [{"meal":"lunch","kcal":\#(eaten),"protein_g":30,"carbs_g":60,"fat_g":20,"first_eaten_at":null,"place":null,"entries":[]}]
        """# : "[]"
        let json = #"""
        {"date":"2026-12-07","profile":null,"target":\#(targetJSON),
         "totals":{"kcal":\#(eaten),"protein_g":30,"carbs_g":60,"fat_g":20},"meals":\#(mealJSON),"history":[]}
        """#
        return try JSONDecoder().decode(FuelDay.self, from: Data(json.utf8))
    }

    func testCaloriesCell() throws {
        let left = FuelCopy.caloriesCell(try fuelDay(target: 1940, eaten: 1550), context: ctx)
        XCTAssertEqual(left.label, "Calories")
        XCTAssertEqual(left.figure, .value("1,550"))
        XCTAssertEqual(left.note, "390 left")
        XCTAssertEqual(FuelCopy.caloriesCell(try fuelDay(target: 1940, eaten: 1920), context: ctx).note, "On target")
        XCTAssertEqual(FuelCopy.caloriesCell(try fuelDay(target: 1940, eaten: 1915), context: ctx).note, "25 left")
        XCTAssertEqual(FuelCopy.caloriesCell(try fuelDay(target: 1940, eaten: 1960), context: ctx).note, "On target")
        XCTAssertEqual(FuelCopy.caloriesCell(try fuelDay(target: 1940, eaten: 3100), context: ctx).note, "1,160 over")
        let none = FuelCopy.caloriesCell(try fuelDay(target: 1550, eaten: 0, meals: false), context: ctx)
        XCTAssertEqual(none.figure, .value("—"))
        XCTAssertEqual(none.note, "1,550 to eat")
        let untargeted = FuelCopy.caloriesCell(try fuelDay(target: nil, eaten: 800), context: ctx)
        XCTAssertEqual(untargeted.figure, .value("800"))
        XCTAssertEqual(untargeted.note, "Set your targets")
        XCTAssertEqual(FuelCopy.caloriesCell(try fuelDay(target: nil, eaten: 0, meals: false), context: ctx).figure, .value("—"))
    }
}
