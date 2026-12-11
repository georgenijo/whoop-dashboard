import XCTest
@testable import Coach

/// Fuel's payloads and words, from synthetic days (no real data).
final class FuelTests: XCTestCase {
    private let context = TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }())

    /// The server's day for the reference tracker: 2,150 base plus a 6 mi run.
    private let dayJSON = #"""
    {"date":"2026-12-10","profile":{"goal":"train","weight_kg":72,"training_for":"A half marathon in March","base_kcal":2150,"base_source":"Whoop measured","protein_g":130,"fat_g":65,"created_at":"x","updated_at":"x"},
     "target":{"kcal":2800,"base_kcal":2150,"workout_kcal":650,"workouts":[{"id":"r","sport":"running","kcal":650,"distance_m":9656,"start":null}],"protein_g":130,"carbs_g":424,"fat_g":65},
     "totals":{"kcal":1515,"protein_g":58,"carbs_g":117,"fat_g":93},
     "meals":[{"meal":"dinner","kcal":1360,"protein_g":62,"carbs_g":84,"fat_g":86,"first_eaten_at":"2026-12-11T00:42:00.000Z","place":"Dave's Hot Chicken",
               "entries":[{"id":7,"date":"2026-12-10","eaten_at":"2026-12-11T00:42:00.000Z","meal":"dinner","name":"Hot slider","quantity":2,"unit":"slider","kcal":1360,"protein_g":62,"carbs_g":84,"fat_g":86,"source":"published","source_title":"Dave's nutrition","source_url":null,"confidence":"high","place":"Dave's Hot Chicken","estimate_id":"e1","origin":"sheet","created_at":"x"}]}],
     "history":[{"date":"2026-12-01","kcal":2400},{"date":"2026-12-05","kcal":2600},{"date":"2026-12-09","kcal":2200}]}
    """#

    private func day() throws -> FuelDay {
        try JSONDecoder().decode(FuelDay.self, from: Data(dayJSON.utf8))
    }

    func testDecodesTheServerDay() throws {
        let day = try day()
        XCTAssertEqual(day.profile?.baseKcal, 2150)
        XCTAssertEqual(day.target?.workouts.first?.distanceM, 9656)
        XCTAssertEqual(day.meals.first?.entries.first?.estimateId, "e1")
        XCTAssertNil(day.suggestion)
    }

    func testHeroSaysWhatIsLeftAndWhereTheTargetComesFrom() throws {
        let hero = FuelCopy.hero(try day(), context: context)
        XCTAssertEqual(hero.figure, "1,515")
        XCTAssertNil(hero.unit)
        XCTAssertEqual(hero.lead, "Calories eaten today.")
        XCTAssertEqual(hero.rest, "1,285 left of 2,800: 2,150 base and 650 for your 6.0 mi run.")
        XCTAssertEqual(hero.quiet, "Training for a half marathon in March.")
        var named = try day()
        named.profile?.trainingFor = "Boston half in April"
        XCTAssertEqual(FuelCopy.hero(named, context: context).quiet, "Training for Boston half in April.")
    }

    func testHeroOverTargetAndWithoutTargets() throws {
        var over = try day()
        over.totals.kcal = 2950
        XCTAssertEqual(FuelCopy.hero(over, context: context).rest, "150 over 2,800: 2,150 base and 650 for your 6.0 mi run.")
        var rest = try day()
        rest.meals = []
        rest.target?.workouts = []
        rest.target?.workoutKcal = 0
        rest.target?.kcal = 2150
        XCTAssertEqual(FuelCopy.hero(rest, context: context).lead, "Nothing logged yet.")
        XCTAssertEqual(FuelCopy.hero(rest, context: context).rest, "Today asks for 2,150, a day without training.")
        var none = try day()
        none.target = nil
        none.profile = nil
        XCTAssertEqual(FuelCopy.hero(none, context: context).rest, "Set your targets to see what’s left.")
    }

    func testMacroRowsCountDownAndProteinIsNeverOver() throws {
        let rows = FuelCopy.macroRows(try day(), context: context)
        XCTAssertEqual(rows.map(\.note), ["72 g to go of 130", "307 g to go of 424", "28 g over 65"])
        let protein = FuelCopy.macroRow(id: "p", label: "Protein", eaten: 150, target: 130, floor: true, context: context)
        XCTAssertEqual(protein.note, "Reached 130 g")
    }

    func testTodayRow() throws {
        XCTAssertEqual(FuelCopy.todayRow(try day(), context: context),
                       .init(id: "fuel", figure: .value("1,515"), label: "Calories eaten", note: "1,285 left of 2,800"))
        var empty = try day()
        empty.meals = []
        empty.totals = .zero
        XCTAssertEqual(FuelCopy.todayRow(empty, context: context).note, "Nothing logged yet · 2,800 to eat")
        var unset = try day()
        unset.target = nil
        XCTAssertEqual(FuelCopy.todayRow(unset, context: context).note, "Set your targets")
    }

    func testEntryRowsAndAmounts() throws {
        let entry = try XCTUnwrap(try day().meals.first?.entries.first)
        XCTAssertEqual(FuelCopy.entryRow(entry, context: context).note, "2 sliders · Published numbers")
        XCTAssertEqual(FuelCopy.amount(0.5, unit: "regular", context: context), "½ regular")
        XCTAssertEqual(FuelCopy.amount(2, unit: "1.5 oz cup", context: context), "2 × 1.5 oz cup")
        XCTAssertEqual(FuelCopy.amount(1, unit: "6 oz fillet", context: context), "6 oz fillet")
        XCTAssertEqual(FuelCopy.amount(0.5, unit: "16 oz", context: context), "½ × 16 oz")
        XCTAssertEqual(FuelCopy.amount(3, unit: "patty", context: context), "3 patties")
        XCTAssertNil(FuelCopy.amount(1, unit: nil, context: context))
        XCTAssertEqual(FuelCopy.mealHeading(try day().meals[0], context: context), "Dinner, 7:42\u{202F}PM · Dave's Hot Chicken")
    }

    func testGroundIsTheFinishedDaysOnly() throws {
        let ground = try XCTUnwrap(FuelCopy.ground(try day(), context: context))
        XCTAssertEqual(ground.days, 14)
        // Dec 1, 5 and 9 against Dec 10: 9, 5 and 1 days back.
        XCTAssertEqual(ground.samples.map(\.day), [5, 9, 13])
        XCTAssertEqual(ground.averageLabel, "Average 2,400 kcal")
        XCTAssertEqual(ground.startLabel, "Nov 26")
        var short = try day()
        short.history.removeLast()
        XCTAssertNil(FuelCopy.ground(short, context: context))
    }

    func testEstimateDecodesWithIndexesAndTotals() throws {
        let json = #"{"estimate_id":"e","place":null,"meal":"dinner","date":"2026-12-10","eaten_at":"2026-12-10T23:42:00Z","items":[{"name":"Hot slider","quantity":2,"unit":"slider","step":1,"per_unit":{"kcal":680,"protein_g":31,"carbs_g":42,"fat_g":43},"source":"published","source_title":"Dave's","source_url":null,"confidence":"high","note":null},{"name":"Sauce","quantity":1,"unit":null,"step":1,"per_unit":{"kcal":290,"protein_g":0,"carbs_g":3,"fat_g":30},"source":"photo_estimate","source_title":null,"source_url":null,"confidence":"low","note":"Seen in the photo; not mentioned in your note"}]}"#
        var estimate = try JSONDecoder().decode(FuelEstimate.self, from: Data(json.utf8))
        XCTAssertEqual(estimate.items.map(\.index), [0, 1])
        XCTAssertEqual(estimate.total.kcal, 1650)
        XCTAssertEqual(FuelCopy.reviewCaption(estimate, context: context), "1,650 kcal in 2 items. Check the amounts, then log.")
        XCTAssertEqual(FuelCopy.reviewNote(estimate.items[1], context: context),
                       "Estimated\nSeen in the photo; not mentioned in your note")
        estimate.items[1].quantity = 0
        XCTAssertEqual(FuelCopy.reviewNote(estimate.items[1], context: context), "Removed")
        XCTAssertEqual(FuelCopy.reviewCaption(estimate, context: context), "1,360 kcal in 1 item. Check the amounts, then log.")
    }

    func testMealForTheTimeOfDay() {
        func at(_ h: Int, _ m: Int) -> Date { context.calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: h, minute: m))! }
        XCTAssertEqual(FuelMeal.at(at(7, 30), calendar: context.calendar), .breakfast)
        XCTAssertEqual(FuelMeal.at(at(12, 0), calendar: context.calendar), .lunch)
        XCTAssertEqual(FuelMeal.at(at(19, 42), calendar: context.calendar), .dinner)
        XCTAssertEqual(FuelMeal.at(at(23, 30), calendar: context.calendar), .snack)
    }

    func testOnboardingCarbsLineAndCaption() {
        XCTAssertEqual(FuelOnboardingCopy.carbsLine(baseKcal: 2150, proteinG: 130, fatG: 65), "Carbs take the rest: 261 g on a day without training.")
        XCTAssertEqual(FuelOnboardingCopy.carbsLine(baseKcal: 1500, proteinG: 300, fatG: 100),
                       "Protein and fat take all the calories. Lower one of them.")
        let measured = FuelSuggestion(goal: .train, restDayKcal: 2150, baseKcal: 2150, baseSource: "Whoop measured",
                                      weightKg: 72, proteinG: 130, fatG: 65)
        XCTAssertEqual(FuelOnboardingCopy.amountCaption(suggestion: measured, current: nil),
                       "Your Whoop measured about 2,150 on days without a workout. Days you train add what the workout burned.")
    }

    func testFixturesDecode() throws {
        let day = try XCTUnwrap(FuelFixtures.body(for: "/api/fuel", query: [:]))
        let decoded = try JSONDecoder().decode(FuelDay.self, from: Data(day.utf8))
        XCTAssertEqual(decoded.meals.count, 2)
        XCTAssertNotNil(FuelCopy.ground(decoded))
        let logged = try XCTUnwrap(FuelFixtures.body(for: "/api/fuel/entries", query: [:]))
        XCTAssertEqual(try JSONDecoder().decode(FuelLogged.self, from: Data(logged.utf8)).day.meals.count, 3)
        var parser = SSEEventParser()
        var names: [String] = []
        for line in FuelFixtures.estimateEvents.joined().components(separatedBy: "\n") {
            if let frame = parser.consume(line) {
                names.append(frame.name)
                if frame.name == "estimate" {
                    XCTAssertEqual(try JSONDecoder().decode(FuelEstimate.self, from: Data(frame.data.utf8)).items.count, 4)
                }
            }
        }
        XCTAssertEqual(names, ["reading", "reading", "estimate"])
    }

    func testCoachNamesTheFoodTools() {
        XCTAssertEqual(CoachReadSummary.sentence([.init(name: "query_food", rows: 1, durationMs: 10),
                                                  .init(name: "estimate_food", rows: nil, durationMs: 10)]),
                       "Read 1 day of food. Estimated the food.")
    }

    // MARK: Plate spinner

    func testPlateFillsWedgeByWedgeThenEmptiesAndTurns() {
        let start = FuelPlateSpinner.frame(at: 0)
        XCTAssertEqual(start.fills.filter { $0 > 0.001 }.count, 0)
        XCTAssertEqual(start.turn, 0)
        // Mid-round the earlier wedges are further along than the later ones.
        let mid = FuelPlateSpinner.frame(at: FuelPlateSpinner.beat * 4)
        XCTAssertGreaterThan(mid.fills[0], 0.9)
        XCTAssertEqual(mid.fills[7], 0, accuracy: 0.0001)
        // Full plate before the rest, faded out by the end of the round.
        let full = FuelPlateSpinner.frame(at: Double(FuelPlateSpinner.wedges + 1) * FuelPlateSpinner.beat)
        XCTAssertTrue(full.fills.allSatisfy { $0 > 0.9 })
        XCTAssertEqual(full.fade, 1)
        XCTAssertEqual(FuelPlateSpinner.frame(at: FuelPlateSpinner.round - 0.0001).fade, 0, accuracy: 0.01)
        // The next round starts an eighth of a turn on.
        XCTAssertEqual(FuelPlateSpinner.frame(at: FuelPlateSpinner.round + 0.001).turn, 1)
    }
}
