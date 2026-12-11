import XCTest
@testable import Coach

/// The model sheet's reasoning track: where a touch lands and where
/// VoiceOver's adjust moves.
final class ReasoningTrackTests: XCTestCase {
    func testATouchLandsOnTheNearestStop() {
        // Six stops (None to Max) on a 300 pt track: the usable line runs
        // from 11 to 289, a stop every 55.6 pt.
        XCTAssertEqual(ReasoningTrack.index(at: 0, width: 300, count: 6), 0, "left of the line is the first stop")
        XCTAssertEqual(ReasoningTrack.index(at: 11, width: 300, count: 6), 0)
        XCTAssertEqual(ReasoningTrack.index(at: 122, width: 300, count: 6), 2)
        XCTAssertEqual(ReasoningTrack.index(at: 289, width: 300, count: 6), 5)
        XCTAssertEqual(ReasoningTrack.index(at: 400, width: 300, count: 6), 5, "right of the line is the last stop")
        XCTAssertEqual(ReasoningTrack.index(at: 150, width: 300, count: 1), 0, "one stop is always that stop")
    }

    func testAdjustMovesOneStopAndStopsAtTheEnds() {
        XCTAssertEqual(ReasoningTrack.adjusted(from: 2, increment: true, count: 6), 3)
        XCTAssertEqual(ReasoningTrack.adjusted(from: 2, increment: false, count: 6), 1)
        XCTAssertNil(ReasoningTrack.adjusted(from: 5, increment: true, count: 6), "past Max is nothing")
        XCTAssertNil(ReasoningTrack.adjusted(from: 0, increment: false, count: 6), "below None is nothing")
    }

    func testAdjustFromTheModelDefaultPicksAnEnd() {
        XCTAssertEqual(ReasoningTrack.adjusted(from: nil, increment: true, count: 3), 0)
        XCTAssertEqual(ReasoningTrack.adjusted(from: nil, increment: false, count: 3), 2)
        XCTAssertNil(ReasoningTrack.adjusted(from: nil, increment: true, count: 0))
    }
}
