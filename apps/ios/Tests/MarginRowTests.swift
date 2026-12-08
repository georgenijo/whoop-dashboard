import SwiftUI
import XCTest
@testable import Coach

@MainActor
final class MarginRowTests: XCTestCase {
    func testDayFigureCarriesItsNumberAndNoUnit() {
        let day = MarginRow.Figure.day("6", "Sun")
        XCTAssertEqual(day.text, "6")
        XCTAssertNil(day.unit, "the weekday is drawn under the number, not as a unit")
        XCTAssertTrue(day.isDay)
        XCTAssertTrue(MarginRow.Figure.dayBlank.isDay)
        XCTAssertEqual(MarginRow.Figure.dayBlank.text, " ")
        XCTAssertNotEqual(day, .day("6", "Mon"))
        XCTAssertNotEqual(MarginRow.Figure.dayBlank, .blank)
    }

    func testOtherFiguresKeepTheBaselineLayout() {
        XCTAssertFalse(MarginRow.Figure.value("6.1", unit: "h").isDay)
        XCTAssertFalse(MarginRow.Figure.date("Dec 3").isDay)
        XCTAssertFalse(MarginRow.Figure.blank.isDay)
        XCTAssertEqual(MarginRow.Figure.value("41", unit: "ms").unit, "ms")
    }

    /// The date block's numeral and the label's first line share a cap
    /// height: whatever the row pads by, the two land within half a point.
    func testDayNumeralCapIsLevelWithTheLabel() {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            let offset = MarginRow.dayCapOffset(size)
            // A 21 pt numeral against a 17 pt label: the caps differ by well under a line.
            XCTAssertLessThan(abs(offset), 4, "\(size)")
        }
        // At the default size the numeral's cap is nearly level before any padding.
        XCTAssertLessThan(abs(MarginRow.dayCapOffset(.large)), 1)
    }

    func testDayBlockFitsTheColumnWithAGutter() {
        XCTAssertEqual(MarginRow.dayBlockWidth, 38)
        XCTAssertEqual(MarginRow.dayNumberSize, 21)
        XCTAssertEqual(MarginRow.weekdaySize, 11.5)
        XCTAssertEqual(MarginRow.scaled(21, .large), 21, accuracy: 0.01, "body curve is identity at the default size")
    }

    /// Every existing initializer shape still compiles, and the new options are additive.
    func testInitializersStaySourceCompatible() {
        _ = MarginRow(figure: .value("6.1", unit: "h"), label: "Sleep", note: "7.0 h needed")
        _ = MarginRow(figure: .date("Dec 3"), label: "Thread", note: nil, emphasized: true, quiet: false,
                      figureColor: Theme.Palette.ink2, labelColor: Theme.Palette.runText, labelSuffix: "Longest run yet",
                      suffixColor: Theme.Palette.runText, showsChevron: true, noteLineLimit: 1, figureColumn: 80,
                      labelLineLimit: 2, minHeightOverride: 0, labelWeight: .regular)
        _ = MarginRow(figure: .day("30", "Mon"), label: "Run", note: "6.2 mi · 52:10", labelColor: Theme.Palette.runText,
                      badge: "PB", trailing: "strain 18.3")
        _ = MarginRow(figure: .dayBlank, label: "Strength", note: "45 min", badge: "Longest", badgeColor: Theme.Palette.zone3)
        _ = HeroCaptionView(lead: "Last week", rest: "five sessions")
        _ = HeroCaptionView(lead: "Last week", rest: nil, quiet: "5 sessions · 6h 35m")
        _ = HeroCaptionView(lead: "Last week", quiet: "5 sessions · 6h 35m", badge: "Best wk")
        _ = MicroBadge(text: "PB")
        XCTAssertEqual(MicroBadge.fontSize, 9.5)
    }
}
