import XCTest
@testable import Coach

/// The opened work reads in the order it happened, one line per call, in
/// plain words: what the steps are, how each call is phrased, and what the
/// collapsed line says.
final class CoachWorkStepsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func call(_ name: String, rows: Int? = nil, before: Int? = nil, failed: Bool = false,
                      error: String? = nil, range: (String, String)? = nil, summary: String? = nil) -> CoachReadSummary.Call {
        .init(name: name, rows: rows, failed: failed,
              range: range.map { CoachDigestRange(start: $0.0, end: $0.1) },
              digest: summary.map { CoachDigest(summary: $0) }, error: error, notesBefore: before)
    }

    /// "note: …" and "tool: …" for each step, to compare the order at a glance.
    private func shape(_ steps: [CoachReadSummary.Step]) -> [String] {
        steps.map {
            switch $0 {
            case .note(let text): return "note: \(text)"
            case .tool(let tool): return "tool: \(tool.title)"
            case .more(let count): return "more: \(count)"
            }
        }
    }

    // MARK: Order

    func testNotesSitWhereTheyWereSaid() {
        let steps = CoachReadSummary.steps(calls: [
            call("query_recovery", rows: 7, before: 1),
            call("query_sleep", rows: 7, before: 1),
            call("query_strain", rows: 7, before: 2),
        ], notes: ["First recovery.", "Now strain.", "Left over."])
        XCTAssertEqual(shape(steps), [
            "note: First recovery.", "tool: Read 7 days of recovery", "tool: Read 7 nights of sleep",
            "note: Now strain.", "tool: Read 7 days of strain", "note: Left over.",
        ])
    }

    func testALogWithoutNotesBeforeHasTheNotesFirst() {
        let steps = CoachReadSummary.steps(calls: [
            call("query_recovery", rows: 7), call("query_sleep", rows: 7),
        ], notes: ["One.", "Two."])
        XCTAssertEqual(shape(steps), [
            "note: One.", "note: Two.", "tool: Read 7 days of recovery", "tool: Read 7 nights of sleep",
        ])
    }

    func testANoteCountPastTheNotesWeHaveIsClamped() {
        let steps = CoachReadSummary.steps(calls: [call("query_sleep", rows: 1, before: 5)], notes: ["Only one."])
        XCTAssertEqual(shape(steps), ["note: Only one.", "tool: Read 1 night of sleep"])
    }

    func testToolsOnlyAndNotesOnly() {
        XCTAssertEqual(shape(CoachReadSummary.steps(calls: [call("query_sleep", rows: 2, before: 0)], notes: [])),
                       ["tool: Read 2 nights of sleep"])
        XCTAssertEqual(shape(CoachReadSummary.steps(calls: [], notes: ["Just this."])), ["note: Just this."])
    }

    func testPastTwelveToolLinesItSaysHowManyMore() {
        let calls = (0..<15).map { _ in call("query_sleep", rows: 1) }
        let steps = CoachReadSummary.steps(calls: calls, notes: [])
        XCTAssertEqual(steps.count, 13)
        XCTAssertEqual(steps.last, .more(3))
        XCTAssertEqual(CoachReadSummary.steps(calls: Array(calls.prefix(12)), notes: []).count, 12, "twelve fit without a cap")
    }

    func testLiveStepsFollowTheStreamsOrder() {
        var first = LiveToolActivity(id: "a", name: "query_recovery", stage: nil)
        first.isComplete = true
        first.rows = 7
        first.notesBefore = 1
        var second = LiveToolActivity(id: "b", name: "query_strain", stage: nil)
        second.range = CoachDigestRange(start: "2026-11-26", end: "2026-12-10")
        second.notesBefore = 2
        let steps = CoachReadSummary.steps(calls: [first, second].map(CoachReadSummary.Call.init),
                                           notes: ["Recovery first.", "Strain next."])
        XCTAssertEqual(shape(steps), [
            "note: Recovery first.", "tool: Read 7 days of recovery",
            "note: Strain next.", "tool: Reading strain, Nov 26 to Dec 10…",
        ])
    }

    // MARK: Phrasing

    func testEveryTopicReadsAsOneSentenceWithTheDays() {
        let range = ("2026-12-04", "2026-12-11")
        let cases: [(String, Int?, String)] = [
            ("query_recovery", 8, "Read 8 days of recovery, Dec 4 to Dec 11"),
            ("query_sleep", 8, "Read 8 nights of sleep, Dec 4 to Dec 11"),
            ("query_strain", 13, "Read 13 days of strain, Dec 4 to Dec 11"),
            ("query_workouts", 3, "Read 3 workouts, Dec 4 to Dec 11"),
            ("query_naps", 1, "Read 1 nap, Dec 4 to Dec 11"),
            ("query_journal", 5, "Read 5 journal entries, Dec 4 to Dec 11"),
            ("query_daily_snapshot", 23, "Read 23 daily snapshots, Dec 4 to Dec 11"),
            ("query_workout_plans", 2, "Read 2 workout plans, Dec 4 to Dec 11"),
            ("query_food", 4, "Read 4 days of food, Dec 4 to Dec 11"),
            ("query_mystery", 4, "Read 4 rows of mystery, Dec 4 to Dec 11"),
        ]
        for (name, rows, expected) in cases {
            XCTAssertEqual(CoachReadSummary.toolTitle(call(name, rows: rows, range: range)), expected, name)
        }
    }

    func testACallWithNoCountNamesTheTopicAndNeverADashOrALowercaseLabel() {
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_workout_plans")), "Read workout plans")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_daily_snapshot", range: ("2026-12-04", "2026-12-11"))),
                       "Read daily snapshots, Dec 4 to Dec 11")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_food")), "Read food")
        for name in ["query_workout_plans", "query_daily_snapshot", "query_food", "query_sleep"] {
            let title = CoachReadSummary.toolTitle(call(name))
            XCTAssertFalse(title.contains("—"))
            XCTAssertTrue(title.hasPrefix("Read "), title)
        }
    }

    func testNothingFoundAndOneDay() {
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_workouts", rows: 0)), "Found no workouts")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_strain", rows: 1, range: ("2026-12-03", "2026-12-03"))),
                       "Read 1 day of strain, Dec 3")
    }

    func testActionsSayWhatTheyDid() {
        XCTAssertEqual(CoachReadSummary.toolTitle(call("save_workout_plan")), "Saved a workout plan")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("trigger_whoop_sync")), "Synced Whoop")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("log_food")), "Logged food to Fuel")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("estimate_food")), "Estimated the food")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("save_workout_plan", failed: true)), "Saving a workout plan failed")
    }

    func testFailuresSayWhatCouldntBeRead() {
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_sleep", failed: true)), "Couldn’t read sleep")
        XCTAssertEqual(CoachReadSummary.toolTitle(call("query_daily_snapshot", failed: true)), "Couldn’t read daily snapshots")
    }

    func testARunningCallIsReadingWithTheDays() {
        var running = call("query_strain", range: ("2026-11-26", "2026-12-10"))
        running.running = true
        XCTAssertEqual(CoachReadSummary.toolTitle(running), "Reading strain, Nov 26 to Dec 10…")
        running.name = "save_workout_plan"
        XCTAssertEqual(CoachReadSummary.toolTitle(running), "Saving a workout plan…")
    }

    // MARK: What opens under a line

    func testAFindingOpensUnderItsLineAndAnErrorReplacesIt() throws {
        let found = CoachReadSummary.steps(calls: [
            call("query_daily_snapshot", rows: 23, range: ("2026-12-04", "2026-12-11"),
                 summary: "Recovery averaged 60%, sleep 7h 10m, strain 8.3, 3 workouts."),
        ], notes: [])
        guard case .tool(let tool) = found[0] else { return XCTFail() }
        XCTAssertEqual(tool.summary, "Recovery averaged 60%, sleep 7h 10m, strain 8.3, 3 workouts.")
        XCTAssertNil(tool.detail, "no series, no Show the data")
        XCTAssertTrue(tool.isOpenable)

        let failed = CoachReadSummary.steps(calls: [
            call("query_sleep", failed: true, error: "Sleep is unavailable.", summary: "Ignored."),
        ], notes: [])
        guard case .tool(let broken) = failed[0] else { return XCTFail() }
        XCTAssertEqual(broken.error, "Sleep is unavailable.")
        XCTAssertNil(broken.summary)
        XCTAssertTrue(broken.isOpenable)

        let plain = CoachReadSummary.steps(calls: [call("save_workout_plan")], notes: [])
        guard case .tool(let saved) = plain[0] else { return XCTFail() }
        XCTAssertFalse(saved.isOpenable, "nothing to open, no chevron")
    }

    // MARK: Header

    private func log(_ json: String) throws -> CoachWorkLog { try decode(CoachWorkLog.self, json) }

    func testHeaderSaysHowLongCoachWorked() throws {
        let worked = try log(#"{"version":1,"status":"complete","duration_ms":25000,"notes":[],"tools":[{"id":"a","name":"query_sleep","state":"complete","rows":3}]}"#)
        XCTAssertEqual(CoachWorkLogView.header(for: worked), "Worked for 25s")
        XCTAssertEqual(CoachWorkLogView.header(for: worked, stopped: true), "Stopped after 25s")
        let aborted = try log(#"{"version":1,"status":"aborted","duration_ms":4000,"notes":[],"tools":[{"id":"a","name":"query_sleep","state":"complete","rows":3}]}"#)
        XCTAssertEqual(CoachWorkLogView.header(for: aborted), "Stopped after 4s")
        let minutes = try log(#"{"version":1,"status":"complete","duration_ms":65000,"notes":[],"tools":[{"id":"a","name":"query_sleep","state":"complete","rows":3}]}"#)
        XCTAssertEqual(CoachWorkLogView.header(for: minutes), "Worked for 1m 5s")
    }

    func testHeaderFallsBackToTheReadSentenceWithoutATime() throws {
        let untimed = try log(#"{"version":1,"status":"complete","notes":[],"tools":[{"id":"a","name":"query_sleep","state":"complete","rows":3}]}"#)
        XCTAssertEqual(CoachWorkLogView.header(for: untimed), "Read 3 nights of sleep.")
        XCTAssertEqual(CoachWorkLogView.header(for: untimed, stopped: true), "Read 3 nights of sleep. Stopped early.")
        XCTAssertNil(CoachWorkLogView.header(for: nil))
        XCTAssertEqual(CoachWorkLogView.header(for: nil, stopped: true), "Stopped early.")
    }

    func testHeaderHelper() {
        XCTAssertEqual(CoachReadSummary.header(durationMs: 14_200, endedEarly: false, sentence: "Read."), "Worked for 14s")
        XCTAssertEqual(CoachReadSummary.header(durationMs: 4_000, endedEarly: true, sentence: "Read."), "Stopped after 4s")
        XCTAssertEqual(CoachReadSummary.header(durationMs: 0, endedEarly: false, sentence: "Read."), "Read.")
        XCTAssertEqual(CoachReadSummary.header(durationMs: nil, endedEarly: false, sentence: "Read."), "Read.")
        XCTAssertNil(CoachReadSummary.header(durationMs: nil, endedEarly: false, sentence: nil))
        XCTAssertEqual(CoachReadSummary.header(durationMs: 9_200, endedEarly: false, sentence: nil), "Worked for 9s")
        XCTAssertEqual(CoachReadSummary.header(durationMs: 300, endedEarly: false, sentence: nil), "Worked for 1s")
        XCTAssertEqual(CoachReadSummary.header(durationMs: 65_000, endedEarly: false, sentence: nil), "Worked for 1m 5s")
    }

    func testOpenedWorkingStepsDropTheNoteTheLineShows() {
        let note = "Pulling this week’s recovery, sleep and strain first."
        let steps: [CoachReadSummary.Step] = [.note(note)]
        XCTAssertEqual(CoachReadSummary.steps(steps, showing: note), [])
        XCTAssertEqual(CoachReadSummary.steps(steps, showing: "Reading sleep…"), steps)
        let earlier: [CoachReadSummary.Step] = [.note(note), .note("Then sleep.")]
        XCTAssertEqual(CoachReadSummary.steps(earlier, showing: note), earlier)
    }

    // MARK: Decoding

    func testNotesBeforeDecodesAndIsOptional() throws {
        let with = try decode(CoachToolActivity.self, #"{"id":"t","name":"query_sleep","state":"complete","notes_before":2}"#)
        XCTAssertEqual(with.notesBefore, 2)
        XCTAssertEqual(CoachReadSummary.Call(with).notesBefore, 2)
        let without = try decode(CoachToolActivity.self, #"{"id":"t","name":"query_sleep","state":"complete"}"#)
        XCTAssertNil(without.notesBefore)
        let bad = try decode(CoachToolActivity.self, #"{"id":"t","name":"query_sleep","state":"complete","rows":4,"notes_before":"2"}"#)
        XCTAssertNil(bad.notesBefore, "a bad order never costs the call")
        XCTAssertEqual(bad.rows, 4)
    }

    func testTheFixtureLogReadsInOrderAndHasTheBrokenShapes() throws {
        let data = try JSONSerialization.data(withJSONObject: FixtureChatReply.workLog)
        let decoded = try JSONDecoder().decode(CoachWorkLog.self, from: data)
        let steps = CoachReadSummary.steps(calls: decoded.tools.map(CoachReadSummary.Call.init), notes: decoded.notes)
        XCTAssertEqual(shape(steps).first, "note: Pulling this week’s recovery, sleep and strain first.")
        let titles = shape(steps).filter { $0.hasPrefix("tool: ") }
        XCTAssertTrue(titles.contains("tool: Read 23 daily snapshots, Dec 4 to Dec 11"), "\(titles)")
        XCTAssertTrue(titles.contains("tool: Read workout plans"), "\(titles)")
        XCTAssertTrue(titles.contains("tool: Saved a workout plan"), "\(titles)")
    }
}
