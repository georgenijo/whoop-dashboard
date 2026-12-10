import XCTest
@testable import Coach

final class DictationTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testMeterLevelsHaveASixtyDecibelFloor() {
        XCTAssertEqual(DictationRules.level(decibels: nil), 0)
        XCTAssertEqual(DictationRules.level(decibels: -.infinity), 0)
        XCTAssertEqual(DictationRules.level(decibels: -60), 0)
        XCTAssertEqual(DictationRules.level(decibels: -80), 0)
        XCTAssertEqual(DictationRules.level(decibels: 0), 1)
        XCTAssertEqual(DictationRules.level(decibels: 3), 1)
        let floor = pow(10, -60.0 / 20)
        let expected = ((pow(10, -20.0 / 20) - floor) / (1 - floor)).squareRoot()
        XCTAssertEqual(DictationRules.level(decibels: -20), expected, accuracy: 1e-9)
        XCTAssertLessThan(DictationRules.level(decibels: -40), DictationRules.level(decibels: -20))
    }

    func testWaveformKeepsTheLastSixtyFourSamples() {
        var levels = DictationRules.silence
        for index in 1...70 { levels = DictationRules.appending(Double(index) / 100, to: levels) }
        XCTAssertEqual(levels.count, 64)
        XCTAssertEqual(levels.last, 0.70)
        XCTAssertEqual(levels.first, 0.07)
        XCTAssertEqual(DictationRules.appending(0.5, to: []).count, 64, "a short buffer starts again from silence")
    }

    func testElapsedTimeReadsAsMinutesAndSeconds() {
        XCTAssertEqual(DictationRules.elapsedLabel(seconds: 0), "0:00")
        XCTAssertEqual(DictationRules.elapsedLabel(seconds: 9), "0:09")
        XCTAssertEqual(DictationRules.elapsedLabel(seconds: 75), "1:15")
        XCTAssertEqual(DictationRules.elapsedLabel(seconds: 300), "5:00")
    }

    func testTranscriptFollowsTheDraftWithOneSpace() {
        let empty = DictationDraftSnapshot(text: "", revision: 0)
        XCTAssertEqual(DictationRules.commit(transcript: " How did I sleep? ", captured: empty, current: empty,
                                             locale: english), .commit("How did I sleep?"))
        let typed = DictationDraftSnapshot(text: "Quick one.", revision: 3)
        XCTAssertEqual(DictationRules.commit(transcript: "How was my recovery", captured: typed, current: typed,
                                             locale: english), .commit("Quick one. How was my recovery"))
        let spaced = DictationDraftSnapshot(text: "Compare ", revision: 1)
        XCTAssertEqual(DictationRules.commit(transcript: "this week", captured: spaced, current: spaced,
                                             locale: english), .commit("Compare this week"))
        XCTAssertEqual(DictationRules.appending("今日", to: "睡眠", locale: Locale(identifier: "ja_JP")), "睡眠今日",
                       "languages that do not space their words get none")
    }

    func testAnEditedDraftDropsTheTranscript() {
        let captured = DictationDraftSnapshot(text: "Run", revision: 2)
        XCTAssertEqual(DictationRules.commit(transcript: "today", captured: captured,
                                             current: DictationDraftSnapshot(text: "Run fast", revision: 3),
                                             locale: english), .stale)
        XCTAssertEqual(DictationRules.commit(transcript: "today", captured: captured,
                                             current: DictationDraftSnapshot(text: "Run", revision: 4),
                                             locale: english), .stale, "typed away and back still counts")
        XCTAssertEqual(DictationRules.commit(transcript: "  ", captured: captured, current: captured,
                                             locale: english), .empty)
    }

    func testSlimComposerKeepsFortyFourPointTargets() {
        let row = ChatComposerRules.rowHeight(lineHeight: 20.29)
        XCTAssertEqual(row, 33)
        XCTAssertLessThanOrEqual(row + 2 * ChatComposerRules.glassInset, 40, "the pill is about 39 pt")
        let target = ComposerHitTarget().path(in: CGRect(x: 0, y: 0, width: 44, height: row)).boundingRect
        XCTAssertEqual(target.height, 44)
        XCTAssertEqual(target.width, 44, "grown only vertically")
        XCTAssertEqual(ChatComposerRules.controlDiameter(textScale: 1, row: row), 30)
        XCTAssertEqual(ChatComposerRules.fieldWidth(composer: 334, modelButton: 44, dictation: true),
                       ChatComposerRules.fieldWidth(composer: 334, modelButton: 44) - 44)
    }
}
