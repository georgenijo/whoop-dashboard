import XCTest
@testable import Coach

final class ChatStartersTests: XCTestCase {
    private func shows(blank: Bool = true, text: String = "", images: Int = 0,
                       busy: Bool = false, dictating: Bool = false) -> Bool {
        ChatStarters.shows(blankPage: blank, text: text, imageCount: images, busy: busy, dictating: dictating)
    }

    func testStartersShowOnABlankChatWithAnEmptyComposer() {
        XCTAssertTrue(shows())
        XCTAssertTrue(shows(text: " \n "))
    }

    func testStartersHideOnceAnythingIsUnderWay() {
        XCTAssertFalse(shows(blank: false))
        XCTAssertFalse(shows(text: "Why is my HRV low?"))
        XCTAssertFalse(shows(images: 1))
        XCTAssertFalse(shows(busy: true))
        XCTAssertFalse(shows(dictating: true))
    }

    func testEachStarterSendsAWholeQuestion() {
        XCTAssertEqual(ChatStarters.all.count, 3)
        XCTAssertEqual(Set(ChatStarters.all.map(\.id)).count, 3)
        for starter in ChatStarters.all {
            XCTAssertFalse(starter.label.isEmpty)
            XCTAssertTrue(starter.prompt.hasSuffix("?") || starter.prompt.hasSuffix("."), starter.prompt)
            XCTAssertLessThanOrEqual(starter.label.count, starter.prompt.count)
        }
    }

    func testFlowWrapsChipsThatPassTheWidth() {
        let laid = StarterFlow.frames(widths: [120, 100, 90], heights: [44, 44, 44], maxWidth: 240, spacing: 8)
        XCTAssertEqual(laid.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 128, y: 0), CGPoint(x: 0, y: 44)])
        XCTAssertEqual(laid.size, CGSize(width: 228, height: 88))
    }

    func testFlowGivesAnOverlongChipTheWholeRow() {
        let laid = StarterFlow.frames(widths: [60, 400], heights: [44, 66], maxWidth: 240, spacing: 8)
        XCTAssertEqual(laid.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 44)])
        XCTAssertEqual(laid.size, CGSize(width: 240, height: 110))
    }
}
