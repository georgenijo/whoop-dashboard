import SwiftUI
import XCTest
@testable import Coach

/// What Coach read, with what each call found: the digest's decoding, the
/// words made from it, and the lines and sheet built on them.
final class CoachReadDigestTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private let digestJSON = """
    {"range":{"start":"2026-11-26","end":"2026-12-10"},
     "summary":"Averaged 10.3. Highest 20.5 on Dec 6, five days above 15.",
     "series":{"label":"Strain","unit":null,"points":[
       {"date":"2026-11-26","value":9.68,"note":"of 2,150"},{"date":"2026-12-06","value":20.5}]}}
    """

    // MARK: Decoding

    func testStoredToolDecodesItsDigest() throws {
        let tool = try decode(CoachToolActivity.self, """
        {"id":"t","name":"query_strain","state":"complete","status":"ok","rows":13,"digest":\(digestJSON)}
        """)
        XCTAssertEqual(tool.digest?.range, CoachDigestRange(start: "2026-11-26", end: "2026-12-10"))
        XCTAssertEqual(tool.digest?.summary, "Averaged 10.3. Highest 20.5 on Dec 6, five days above 15.")
        XCTAssertEqual(tool.digest?.series?.label, "Strain")
        XCTAssertNil(tool.digest?.series?.unit)
        XCTAssertEqual(tool.digest?.series?.points.map(\.value), [9.68, 20.5])
        XCTAssertEqual(tool.digest?.series?.points.first?.note, "of 2,150")
        XCTAssertNotNil(tool.digest?.chartSeries)
    }

    func testOldToolWithoutADigestStillDecodes() throws {
        let tool = try decode(CoachToolActivity.self, """
        {"id":"t","name":"query_food","state":"complete","status":"ok","rows":null,"duration_ms":10}
        """)
        XCTAssertNil(tool.digest)
        XCTAssertNil(tool.rows)
    }

    func testMalformedDigestNeverBreaksTheMessage() throws {
        for digest in ["\"nope\"", "[1,2]", "{\"range\":5,\"summary\":[],\"series\":\"x\"}", "{\"series\":{\"points\":5}}"] {
            let tool = try decode(CoachToolActivity.self, """
            {"id":"t","name":"query_strain","state":"complete","rows":3,"digest":\(digest)}
            """)
            XCTAssertEqual(tool.rows, 3, "digest \(digest) must not cost the call")
            XCTAssertNil(tool.digest?.chartSeries)
        }
    }

    func testAPointThatDoesNotReadIsLeftOut() throws {
        let digest = try decode(CoachDigest.self, """
        {"series":{"points":[{"date":"2026-12-01","value":1},{"date":"2026-12-02","value":"x"},{"value":3},
                             {"date":"2026-12-03","value":3}]}}
        """)
        XCTAssertEqual(digest.series?.points.map(\.date), ["2026-12-01", "2026-12-03"])
    }

    func testASeriesOfOnePointIsNotOpenable() throws {
        let digest = try decode(CoachDigest.self, """
        {"summary":"One day.","series":{"points":[{"date":"2026-12-01","value":1}]}}
        """)
        XCTAssertNil(digest.chartSeries)
        guard case .tool(let tool) = CoachReadSummary.steps(calls: [.init(name: "query_strain", rows: 1, digest: digest)], notes: [])[0] else { return XCTFail() }
        XCTAssertNil(tool.detail)
    }

    func testToolUseEventsCarryTheRangeAndTheDigest() throws {
        let decoder = JSONDecoder()
        let start = try ChatService.decodeEvent("tool_use_start", Data("""
        {"id":"a","name":"query_strain","range":{"start":"2026-11-26","end":"2026-12-10"}}
        """.utf8), decoder)
        guard case .toolUseStart(let id, let name, let range)? = start else { return XCTFail("not a start: \(String(describing: start))") }
        XCTAssertEqual([id, name], ["a", "query_strain"])
        XCTAssertEqual(range?.end, "2026-12-10")

        let end = try ChatService.decodeEvent("tool_use_end", Data("""
        {"id":"a","name":"query_strain","duration_ms":3,"rows":13,"status":"ok","digest":\(digestJSON)}
        """.utf8), decoder)
        guard case .toolUseEnd(_, _, _, let rows, _, _, let digest)? = end else { return XCTFail("not an end") }
        XCTAssertEqual(rows, 13)
        XCTAssertEqual(digest?.series?.points.count, 2)

        // The old payloads: no range, no digest.
        let oldStart = try ChatService.decodeEvent("tool_use_start", Data(#"{"id":"a","name":"query_sleep"}"#.utf8), decoder)
        guard case .toolUseStart(_, _, let none)? = oldStart else { return XCTFail("not a start") }
        XCTAssertNil(none)
        let oldEnd = try ChatService.decodeEvent("tool_use_end", Data(#"{"id":"a","name":"query_sleep","duration_ms":3,"rows":null,"status":"ok"}"#.utf8), decoder)
        guard case .toolUseEnd(_, _, _, _, _, _, let noDigest)? = oldEnd else { return XCTFail("not an end") }
        XCTAssertNil(noDigest)
        // A broken digest on the wire is dropped, not thrown.
        let broken = try ChatService.decodeEvent("tool_use_end", Data(#"{"id":"a","name":"query_sleep","duration_ms":3,"status":"ok","digest":7}"#.utf8), decoder)
        guard case .toolUseEnd(_, _, _, _, _, _, let dropped)? = broken else { return XCTFail("not an end") }
        XCTAssertNil(dropped)
    }

    // MARK: Words

    func testRangeText() {
        func range(_ start: String?, _ end: String?) -> String? {
            CoachReadSummary.rangeText(CoachDigestRange(start: start, end: end))
        }
        XCTAssertEqual(range("2026-11-26", "2026-12-10"), "Nov 26 to Dec 10")
        XCTAssertEqual(range("2026-12-03", "2026-12-03"), "Dec 3")
        XCTAssertEqual(range("2025-12-28", "2026-01-03"), "Dec 28, 2025 to Jan 3")
        XCTAssertEqual(range("2026-12-03", nil), "Dec 3")
        XCTAssertNil(range(nil, nil))
        XCTAssertNil(range("soon", "later"))
        XCTAssertNil(CoachReadSummary.rangeText(nil))
    }

    func testRunningTextNamesTheDays() {
        let range = CoachDigestRange(start: "2026-11-26", end: "2026-12-10")
        XCTAssertEqual(CoachReadSummary.runningText("query_strain", range: range), "Reading strain, Nov 26 to Dec 10…")
        XCTAssertEqual(CoachReadSummary.runningText("query_strain"), "Reading strain…")
        XCTAssertEqual(CoachReadSummary.runningText("trigger_whoop_sync", range: range), "Syncing Whoop…")
    }

    func testValuesAndTheCaptionSplit() {
        XCTAssertEqual(CoachReadSummary.valueText(9.68, unit: nil), "9.7")
        XCTAssertEqual(CoachReadSummary.valueText(2150, unit: "kcal"), "2,150 kcal")
        XCTAssertEqual(CoachReadSummary.valueText(64, unit: "%"), "64%")
        let split = CoachReadSummary.captionSplit("Averaged 10.3. Highest 20.5 on Dec 6, five days above 15.")
        XCTAssertEqual(split.lead, "Averaged 10.3.")
        XCTAssertEqual(split.rest, "Highest 20.5 on Dec 6, five days above 15.")
        XCTAssertEqual(CoachReadSummary.captionSplit("One sentence.").lead, "One sentence.")
        XCTAssertNil(CoachReadSummary.captionSplit("One sentence.").rest)
    }

    func testWorkedForLine() {
        XCTAssertEqual(CoachReadSummary.workedFor(14_200), "Worked for 14s")
        XCTAssertEqual(CoachReadSummary.workedFor(65_000), "Worked for 1m 5s")
        XCTAssertEqual(CoachReadSummary.workedFor(6_000), "Worked for 6s")
        XCTAssertNil(CoachReadSummary.workedFor(nil))
        XCTAssertNil(CoachReadSummary.workedFor(0))
    }

    // MARK: Lines and the sheet

    func testToolLineSaysWhatItReadAndFound() throws {
        let digest = try decode(CoachDigest.self, digestJSON)
        let steps = CoachReadSummary.steps(calls: [.init(name: "query_strain", rows: 13, durationMs: 1, digest: digest)], notes: [])
        guard case .tool(let tool) = steps[0] else { return XCTFail("not a tool line") }
        XCTAssertEqual(tool.title, "Read 13 days of strain, Nov 26 to Dec 10")
        XCTAssertEqual(tool.summary, "Averaged 10.3. Highest 20.5 on Dec 6, five days above 15.")
        XCTAssertTrue(tool.isOpenable)
        let detail = try XCTUnwrap(tool.detail)
        XCTAssertEqual(detail.title, "Strain")
        XCTAssertEqual(detail.subtitle, "Nov 26 to Dec 10, 13 days")
        XCTAssertEqual(detail.newestFirst.map(\.date), ["2026-12-06", "2026-11-26"])
    }

    func testLiveCallUsesItsStartRangeUntilTheDigestArrives() {
        var live = LiveToolActivity(id: "a", name: "query_strain", stage: nil)
        live.range = CoachDigestRange(start: "2026-11-26", end: "2026-12-10")
        live.isComplete = true
        live.rows = 13
        guard case .tool(let tool) = CoachReadSummary.steps(calls: [CoachReadSummary.Call(live)], notes: [])[0] else { return XCTFail() }
        XCTAssertEqual(tool.title, "Read 13 days of strain, Nov 26 to Dec 10")
        XCTAssertNil(tool.detail, "no series, nothing to open")
        XCTAssertFalse(tool.isOpenable, "no finding yet, no chevron")
    }

    func testOldLogsStillReadWell() {
        let tools = CoachReadSummary.steps(calls: [
            .init(name: "query_food", rows: nil, durationMs: 10),
            .init(name: "query_strain", rows: 13, durationMs: 1),
            .init(name: "query_sleep", rows: nil, failed: true),
        ], notes: []).compactMap { step -> CoachReadSummary.Tool? in
            if case .tool(let tool) = step { return tool }
            return nil
        }
        XCTAssertEqual(tools.map(\.title), ["Read food", "Read 13 days of strain", "Couldn’t read sleep"])
        XCTAssertTrue(tools.allSatisfy { !$0.isOpenable && $0.detail == nil })
    }

    func testLandformSamplesKeepTheGapsBetweenDays() {
        let samples = CoachReadSummary.landformSamples([
            .init(date: "2026-12-06", value: 3), .init(date: "2026-12-01", value: 1), .init(date: "2026-12-02", value: 2),
        ])
        XCTAssertEqual(samples.samples.map(\.day), [0, 1, 5])
        XCTAssertEqual(samples.days, 6)
    }

    // MARK: Views

    func testStepsAndTheSheetFitANarrowColumnAtTheLargestTextSize() throws {
        let digest = try decode(CoachDigest.self, digestJSON)
        let calls: [CoachReadSummary.Call] = [
            .init(name: "query_strain", rows: 13, digest: digest),
            .init(name: "query_journal", rows: 12_345),
            .init(name: "query_food", rows: nil),
            .init(name: "query_sleep", rows: nil, running: true),
        ]
        let steps = CoachReadSummary.steps(calls: calls, notes: ["Pulling this week’s recovery, sleep and strain first."])
        for width: CGFloat in [180, 240] {
            let view = CoachWorkSteps(steps: steps)
                .environment(\.dynamicTypeSize, .accessibility5)
            let size = UIHostingController(rootView: view)
                .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(size.width, width + 0.5, "steps overflow a \(width) pt column")
        }
        guard case .tool(let first) = steps[1], let detail = first.detail else { return XCTFail("no detail") }
        let host = UIHostingController(rootView: CoachReadDataSheet(detail: detail))
        XCTAssertGreaterThan(host.sizeThatFits(in: CGSize(width: 390, height: 800)).height, 0)
    }
}
