import XCTest
@testable import Coach

/// The Plans page's "On your watch" rows say what the web's Plans page says
/// (`apps/web/src/lib/plans/scheduled-rows.ts`) for each delivery state.
final class PlansScheduledTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")

    private func decode(_ json: String) throws -> [GarminScheduledWorkout] {
        struct Rows: Decodable { let rows: [Lossy<GarminScheduledWorkout>] }
        return try JSONDecoder().decode(Rows.self, from: Data(json.utf8)).rows.compactMap(\.value)
    }

    func testTheLastErrorIsReadAndAMissingOneIsNil() throws {
        let rows = try decode(#"""
        {"rows":[
          {"id":1,"date":"2026-12-09","name":"Easy 5k","delivery_state":"scheduled","sent_to_device":false,"last_error":"Garmin said no"},
          {"id":2,"date":"2026-12-10","name":"Intervals","delivery_state":"sent","sent_to_device":true,"last_error":null},
          {"id":3,"date":"2026-12-11","name":"Tempo","delivery_state":"created"}
        ]}
        """#)
        XCTAssertEqual(rows.map(\.lastError), ["Garmin said no", nil, nil])
    }

    func testEachDeliveryStateHasTheWebsWords() {
        func note(_ state: String, sent: Bool = false, error: String? = nil) -> String {
            PlansScheduled.note(GarminScheduledWorkout(id: 1, date: "2026-12-09", name: "Run", deliveryState: state,
                                                       sentToDevice: sent, lastError: error)).0
        }
        XCTAssertEqual(note("sent", sent: true), "Sent to your watch. It shows up on its next sync.")
        XCTAssertEqual(note("scheduled"), "On your Garmin calendar. Sent to the watch once it is within a week.")
        XCTAssertEqual(note("scheduled", error: "x"),
                       "On your Garmin calendar. Sending it to the watch didn’t work yet; it retries daily.")
        XCTAssertEqual(note("sent", sent: true, error: "x"),
                       "On your Garmin calendar. Sending it to the watch didn’t work yet; it retries daily.",
                       "a send that failed again after an earlier one is not called sent")
        XCTAssertEqual(note("failed", error: "x"), "Not on your Garmin calendar yet. Ask Coach to try again.")
        XCTAssertEqual(note("created"), "Not on your Garmin calendar yet. Ask Coach to try again.")
        XCTAssertEqual(note("pending"), "Not on your Garmin calendar yet. Ask Coach to try again.")
    }

    func testNeverSaysTheWorkoutIsOnTheWatch() {
        for state in ["pending", "created", "scheduled", "sent", "failed"] {
            for sent in [false, true] {
                for error in [nil, "x"] as [String?] {
                    let (note, _) = PlansScheduled.note(GarminScheduledWorkout(
                        id: 1, date: "2026-12-09", name: "Run", deliveryState: state, sentToDevice: sent, lastError: error))
                    XCTAssertFalse(note.contains("on your watch"), "\(state)/\(sent)/\(String(describing: error)): \(note)")
                }
            }
        }
    }

    func testOnlyAWorkoutOnItsWayWithNothingWrongIsQuiet() {
        func pending(_ state: String, sent: Bool = false, error: String? = nil) -> Bool {
            PlansScheduled.note(GarminScheduledWorkout(id: 1, date: "2026-12-09", name: "Run", deliveryState: state,
                                                       sentToDevice: sent, lastError: error)).pending
        }
        XCTAssertTrue(pending("scheduled"))
        XCTAssertFalse(pending("sent", sent: true), "sent is done, not pending")
        XCTAssertFalse(pending("scheduled", error: "x"), "a stuck send is not quiet")
        XCTAssertFalse(pending("failed", error: "x"))
    }

    func testRowsAreDatedByDayOfMonthOverWeekdayInServerOrder() {
        let rows = PlansScheduled.rows([
            GarminScheduledWorkout(id: 7, date: "2026-12-11", name: "Tempo", deliveryState: "scheduled"),
            GarminScheduledWorkout(id: 3, date: "2027-01-02", name: "Long run", deliveryState: "sent", sentToDevice: true),
        ], locale: locale)
        XCTAssertEqual(rows.map(\.id), [7, 3])
        XCTAssertEqual(rows.map(\.dayNumber), ["11", "2"])
        XCTAssertEqual(rows.map(\.weekday), ["Fri", "Sat"])
        XCTAssertEqual(rows.map(\.name), ["Tempo", "Long run"])
        XCTAssertEqual(rows.map(\.pending), [true, false])
    }

    func testAnUnreadableDateKeepsTheRowWithABlankFigure() {
        let rows = PlansScheduled.rows([GarminScheduledWorkout(id: 1, date: "soon", name: "Run", deliveryState: "scheduled")],
                                       locale: locale)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].dayNumber, "")
        XCTAssertEqual(rows[0].weekday, "")
    }
}
