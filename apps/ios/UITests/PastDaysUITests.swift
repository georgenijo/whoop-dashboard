import XCTest

/// Stepping Today and Fuel through past days, against the offline fixtures
/// (`DayFixtures`): the day's controls in the rail or title row, the calendar sheet, Back
/// to today, and Fuel opening on the day Today is showing.
///
///     xcodebuild test -scheme CoachUI -destination 'id=<simulator>' -only-testing:CoachUITests/PastDaysUITests
final class PastDaysUITests: CoachUITestCase {
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func title(in app: XCUIApplication) -> XCUIElement { element("today-title", in: app) }

    /// Waits for the Today title to read `text`.
    private func expectTitle(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = title(in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the Today title is missing", file: file, line: line)
        let gone = NSPredicate(format: "label == %@", text)
        let wait = expectation(for: gone, evaluatedWith: title)
        wait.assertForOverFulfill = false
        XCTWaiter().wait(for: [wait], timeout: 10)
        XCTAssertEqual(title.label, text, file: file, line: line)
    }

    private func tap(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = element(id, in: app)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(id) is missing", file: file, line: line)
        button.tap()
    }

    private func openToday() -> XCUIApplication {
        let app = launch()
        tabButton("Today", in: app).tap()
        expectTitle("Today", in: app)
        return app
    }

    func testPreviousGoesToYesterdayAndNextGoesBackToToday() {
        let app = openToday()
        let picker = element("today-day-pick", in: app)
        let account = element("open-settings", in: app)
        if tabButton("Today", in: app).frame.midX > app.windows.firstMatch.frame.maxX * 0.8 {
            XCTAssertEqual(picker.frame.midX, account.frame.midX, accuracy: 3)
            XCTAssertGreaterThan(picker.frame.minY, account.frame.maxY)
        }
        XCTAssertFalse(element("today-day-next", in: app).isEnabled, "there is no day after today")
        tap("today-day-prev", in: app)
        expectTitle("Yesterday", in: app)
        XCTAssertTrue(element("today-day-next", in: app).isEnabled)
        XCTAssertTrue(element("today-back-to-today", in: app).waitForExistence(timeout: 5))
        tap("today-day-next", in: app)
        expectTitle("Today", in: app)
        XCTAssertFalse(element("today-day-next", in: app).isEnabled)
        XCTAssertFalse(element("today-back-to-today", in: app).exists)
    }

    func testTheCalendarOpensAndChoosingADayChangesTheTitle() {
        let app = openToday()
        tap("today-day-pick", in: app)
        XCTAssertTrue(element("day-picker-done", in: app).waitForExistence(timeout: 10), "the calendar did not open")

        let target = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
        let key = DateFormatter.ymd.string(from: target)
        let cell = element("day-picker-\(key)", in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "no cell for \(key)")
        var tries = 0
        while !cell.isHittable, tries < 4 { app.swipeDown(); tries += 1 }
        cell.tap()

        expectTitle(DateFormatter.weekday.string(from: target), in: app)
        XCTAssertFalse(element("day-picker-done", in: app).exists, "choosing a day closes the calendar")
    }

    func testTheCalendarsTodayButtonGoesHome() {
        let app = openToday()
        tap("today-day-prev", in: app)
        expectTitle("Yesterday", in: app)
        tap("today-day-pick", in: app)
        XCTAssertTrue(element("day-picker-done", in: app).waitForExistence(timeout: 10))
        app.buttons["Today"].firstMatch.tap()
        expectTitle("Today", in: app)
    }

    func testBackToTodayBringsAPastDayHome() {
        let app = openToday()
        tap("today-day-prev", in: app)
        tap("today-day-prev", in: app)
        expectTitle(DateFormatter.weekday.string(from: Calendar.current.date(byAdding: .day, value: -2, to: Date())!), in: app)
        tap("today-back-to-today", in: app)
        expectTitle("Today", in: app)
    }

    func testDailyMetricFollowsTodayAndKeepsItsDayWhenChangingRange() throws {
        let app = openToday()
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Uses the folded Today grid")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMdy")
        func check(_ offset: Int, days: Int = 30) {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
            let prefix = offset == 0 ? "Today" : formatter.string(from: date)
            let reading = element("metric-reading", in: app)
            let predicate = NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", prefix, "\(days)-day average")
            let match = XCTNSPredicateExpectation(predicate: predicate, object: reading)
            XCTAssertEqual(XCTWaiter().wait(for: [match], timeout: 8), .completed, "Expected \(prefix) and \(days) days")
        }
        tap("today-day-prev", in: app)
        expectTitle("Yesterday", in: app)
        tap("today-cell-hrv", in: app)
        check(-1)
        tap("metric-day-prev", in: app)
        check(-2)
        app.buttons["90 days"].tap()
        check(-2, days: 90)
        tap("metric-day-next", in: app)
        check(-1, days: 90)
        tap("metric-day-pick", in: app)
        tap("metric-calendar-today", in: app)
        check(0, days: 90)
        XCTAssertFalse(element("metric-day-next", in: app).isEnabled)
    }

    func testFuelOpensOnTheDayTodayIsShowing() {
        let app = openToday()
        tap("today-day-prev", in: app)
        expectTitle("Yesterday", in: app)
        tap("today-fuel", in: app)

        XCTAssertTrue(element("fuel-page", in: app).waitForExistence(timeout: 10), "Fuel did not open")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let line = DateFormatter.fullDate.string(from: yesterday)
        XCTAssertTrue(app.staticTexts[line].waitForExistence(timeout: 10), "Fuel should open on \(line)")
        XCTAssertTrue(app.buttons["Back to today"].waitForExistence(timeout: 5), "Fuel on a past day offers Back to today")
        XCTAssertTrue(app.buttons["Next day"].isEnabled)

        app.buttons["Back to today"].tap()
        XCTAssertTrue(app.staticTexts[DateFormatter.fullDate.string(from: Date())].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Next day"].isEnabled)
    }
}

private extension DateFormatter {
    static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = format
        return f
    }

    static let ymd = make("yyyy-MM-dd")
    static let weekday = make("EEEE")
    static let fullDate = make("EEEE, MMMM d")
}
