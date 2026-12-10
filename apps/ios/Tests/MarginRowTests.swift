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
                      trailing: "strain 18.3")
        _ = HeroCaptionView(lead: "Last week", rest: "five sessions")
        _ = HeroCaptionView(lead: "Last week", rest: nil, quiet: "5 sessions · 6h 35m")
    }

    // MARK: A group's figure column

    /// A five-digit figure with its unit is wider than the pane's 96 pt
    /// column: the group's column grows to hold it, gutter included.
    func testAGroupsColumnGrowsToItsWidestFigure() {
        let short: [MarginRow.Figure] = [.value("41", unit: "ms"), .value("6.1", unit: "h")]
        XCTAssertEqual(MarginRow.figureColumn(for: short, base: 96, rowWidth: 340, dynamicTypeSize: .large), 96,
                       "Figures that fit keep the pane's column")
        let long: [MarginRow.Figure] = short + [.value("15,418", unit: "steps"), .value("10.85", unit: "mi")]
        let widest = long.map { MarginRow.figureWidth($0, .large) }.max() ?? 0
        XCTAssertGreaterThan(widest, 96)
        XCTAssertEqual(MarginRow.figureColumn(for: long, base: 96, rowWidth: 340, dynamicTypeSize: .large), widest)
        XCTAssertGreaterThanOrEqual(widest - MarginRow.figureWidth(.value("15,418"), .large), 0)
    }

    func testAMeasuredColumnLeavesTheWordsMostOfTheRow() {
        let huge: [MarginRow.Figure] = [.value("1,234,567", unit: "steps")]
        let column = MarginRow.figureColumn(for: huge, base: 96, rowWidth: 300, dynamicTypeSize: .large)
        XCTAssertEqual(column, (300 * MarginRow.widestColumnShare).rounded(.down))
        // A narrow row never pushes the column under the pane's own.
        XCTAssertEqual(MarginRow.figureColumn(for: huge, base: 96, rowWidth: 120, dynamicTypeSize: .large), 96)
    }

    func testFigureWidthCountsOnlyValueFigures() {
        XCTAssertEqual(MarginRow.figureWidth(.day("6", "Sun"), .large), 0)
        XCTAssertEqual(MarginRow.figureWidth(.blank, .large), 0)
        XCTAssertEqual(MarginRow.figureWidth(.value(""), .large), 0)
        XCTAssertGreaterThan(MarginRow.figureWidth(.value("10.85", unit: "mi"), .xxxLarge),
                             MarginRow.figureWidth(.value("10.85", unit: "mi"), .large), "The column follows the text size")
    }

    // MARK: Lens

    func testLensWordsWrapToAnotherLineWhenTheyDoNotFit() {
        let sizes = [CGSize(width: 40, height: 44), CGSize(width: 60, height: 44), CGSize(width: 70, height: 44),
                     CGSize(width: 60, height: 44)]
        let one = LensFlow.rows(sizes: sizes, width: 400, spacing: 18)
        XCTAssertEqual(one.origins.map(\.y), [0, 0, 0, 0])
        XCTAssertEqual(one.origins.map(\.x), [0, 58, 136, 224])
        XCTAssertEqual(one.size, CGSize(width: 284, height: 44))
        let two = LensFlow.rows(sizes: sizes, width: 200, spacing: 18)
        XCTAssertEqual(two.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 58, y: 0), CGPoint(x: 0, y: 44), CGPoint(x: 88, y: 44)])
        XCTAssertEqual(two.size.height, 88)
        // A word wider than the column still gets a line of its own.
        let wide = LensFlow.rows(sizes: [CGSize(width: 300, height: 44), CGSize(width: 50, height: 44)], width: 200, spacing: 18)
        XCTAssertEqual(wide.origins.map(\.y), [0, 44])
    }
}
