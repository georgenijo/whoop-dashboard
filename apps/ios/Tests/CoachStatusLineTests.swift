import XCTest
@testable import Coach

/// The status line while Coach works, and the pixel wave beside it.
final class CoachStatusLineTests: XCTestCase {
    // MARK: Stream

    func testStatusEventDecodes() throws {
        let event = try ChatService.decodeEvent("status", Data(#"{"text":"Pulling this week’s recovery."}"#.utf8), JSONDecoder())
        guard case .status(let text)? = event else { return XCTFail("Expected a status event") }
        XCTAssertEqual(text, "Pulling this week’s recovery.")
    }

    func testStatusIsNeverPartOfTheAnswer() {
        var stream = CoachStreamText()
        stream.setStatus("Pulling this week’s")
        stream.setStatus("Pulling this week’s recovery.")
        XCTAssertEqual(stream.status, "Pulling this week’s recovery.")
        XCTAssertEqual(stream.text, "")
        XCTAssertFalse(stream.hasVisibleText)
    }

    func testToolStartFoldsTheStatusIntoNotes() {
        var stream = CoachStreamText()
        stream.setStatus("Reading 7 nights of sleep timing.")
        stream.toolStarted()
        XCTAssertNil(stream.status)
        XCTAssertEqual(stream.notes, ["Reading 7 nights of sleep timing."])
        stream.setStatus("Checking Dec 6.")
        stream.toolStarted()
        XCTAssertEqual(stream.notes, ["Reading 7 nights of sleep timing.", "Checking Dec 6."])
    }

    func testAnswerReplacesTheStatusLine() {
        var stream = CoachStreamText()
        stream.setStatus("Checking Dec 6.")
        stream.append("Go moderate today.")
        XCTAssertNil(stream.status)
        XCTAssertEqual(stream.text, "Go moderate today.")
        XCTAssertTrue(stream.notes.isEmpty)
    }

    func testNarrationStreamedAsTextStillFolds() {
        // An older server streams narration as text: the client folds it as before.
        var stream = CoachStreamText()
        stream.append("Checking your runs.")
        stream.toolStarted()
        XCTAssertEqual(stream.notes, ["Checking your runs."])
        XCTAssertEqual(stream.text, "")
    }

    // MARK: The one line

    func testLineShowsTheStatusFirst() {
        var running = LiveToolActivity(id: "s", name: "query_sleep", stage: nil)
        XCTAssertEqual(LiveCoachWorkView.line(status: "Checking Dec 6.", notes: ["Earlier."], tools: [running]), "Checking Dec 6.")
        XCTAssertEqual(LiveCoachWorkView.line(status: nil, notes: ["Reading sleep timing."], tools: [running]),
                       "Reading sleep timing.")
        XCTAssertEqual(LiveCoachWorkView.line(status: nil, notes: [], tools: [running]),
                       CoachReadSummary.runningText("query_sleep"))
        running.isComplete = true
        XCTAssertEqual(LiveCoachWorkView.line(status: nil, notes: ["Reading sleep timing."], tools: [running]),
                       "Writing the answer…")
        XCTAssertEqual(LiveCoachWorkView.line(status: nil, notes: [], tools: []), "Thinking…")
    }

    // MARK: Pixel wave

    func testDelaysRunFromTheMiddleLeftToTheRightCorners() {
        let delays = (0..<9).map(CoachPixelWave.delay)
        XCTAssertEqual(delays.map { Int(($0 * 1000).rounded()) }, [90, 180, 270, 0, 90, 180, 90, 180, 270])
    }

    func testFrameMatchesTheKeyframes() {
        // Before its delay a square rests at 22%.
        XCTAssertEqual(CoachPixelWave.frame(2, at: 0.1).opacity, 0.22, accuracy: 0.0001)
        // The middle-left square starts at once: 16% at 88% size, 92% at full size mid-cycle.
        let start = CoachPixelWave.frame(3, at: 0)
        XCTAssertEqual(start.opacity, 0.16, accuracy: 0.0001)
        XCTAssertEqual(start.scale, 0.88, accuracy: 0.0001)
        let crest = CoachPixelWave.frame(3, at: CoachPixelWave.period / 2)
        XCTAssertEqual(crest.opacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(crest.scale, 1, accuracy: 0.0001)
        // And it loops every 650 ms.
        XCTAssertEqual(CoachPixelWave.frame(3, at: CoachPixelWave.period).opacity, 0.16, accuracy: 0.0001)
    }

    func testEaseInOutMatchesCSS() {
        XCTAssertEqual(CoachPixelWave.easeInOut(0), 0, accuracy: 0.0001)
        XCTAssertEqual(CoachPixelWave.easeInOut(0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(CoachPixelWave.easeInOut(1), 1, accuracy: 0.0001)
        // cubic-bezier(0.42, 0, 0.58, 1) at x = 0.25 is about 0.129.
        XCTAssertEqual(CoachPixelWave.easeInOut(0.25), 0.129, accuracy: 0.002)
    }
}
