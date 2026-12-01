import Foundation
import XCTest
@testable import Coach

final class RecoveryOutlookTests: XCTestCase {
    private func decode(_ json: String) throws -> RecoveryOutlookPayload {
        try JSONDecoder().decode(RecoveryOutlookPayload.self, from: Data(json.utf8))
    }

    private let okJSON = #"""
    {"enabled":true,"outlook":{"status":"ok","today":"2026-11-30","targetDate":"2026-12-01",
     "todayStrain":11.24,"strainBucket":"moderate","assumedSleep":"fair",
     "headline":{"low":55,"high":72,"median":64,"n":18,"basis":"cell","confidence":"medium"},
     "scenarios":[
       {"sleep":"short","label":"Under 70% of sleep need","band":{"low":30,"high":48,"median":40,"n":9,"basis":"sleep","confidence":"low"}},
       {"sleep":"fair","label":"70–84% of sleep need","band":{"low":55,"high":72,"median":64,"n":18,"basis":"cell","confidence":"medium"}},
       {"sleep":"met","label":"85%+ of sleep need","band":{"low":20,"high":90,"median":70,"n":40,"basis":"overall","confidence":"low"}}],
     "levers":[{"key":"sleep_hours","change":"+1 h of sleep tonight","points":6,"n":40},
               {"key":"strain","change":"2 less strain today","points":-3,"n":38}],
     "scoredDays":40,"start":"2026-10-22","end":"2026-11-30"}}
    """#

    private func ready() throws -> RecoveryOutlook.Ready {
        guard case let .ok(r)? = try decode(okJSON).outlook else {
            XCTFail("expected ok")
            throw CancellationError()
        }
        return r
    }

    // MARK: Decoding

    func testDisabledPayloadDecodesToNoOutlook() throws {
        let payload = try decode(#"{"enabled":false,"outlook":null}"#)
        XCTAssertFalse(payload.enabled)
        XCTAssertNil(payload.outlook)
    }

    func testInsufficientDecodes() throws {
        let payload = try decode(#"{"enabled":true,"outlook":{"status":"insufficient","scoredDays":5,"minDays":14}}"#)
        XCTAssertEqual(payload.outlook, .insufficient(scoredDays: 5, minDays: 14))
        XCTAssertEqual(RecoveryOutlookFormat.insufficientText(scoredDays: 5, minDays: 14),
                       "5 of 14 scored recovery days — keep wearing your strap and check back")
        XCTAssertEqual(RecoveryOutlookFormat.subtitle(.insufficient(scoredDays: 5, minDays: 14)),
                       "Based only on your own past days")
    }

    func testOkDecodes() throws {
        let r = try ready()
        XCTAssertEqual(r.targetDate, "2026-12-01")
        XCTAssertEqual(r.headline.median, 64)
        XCTAssertEqual(r.scenarios.map(\.sleep), ["short", "fair", "met"])
        XCTAssertEqual(r.levers.map(\.points), [6, -3])
    }

    func testUnknownStatusFailsToDecode() {
        XCTAssertThrowsError(try decode(#"{"enabled":true,"outlook":{"status":"weird"}}"#))
    }

    func testNullStrainAndSleepDecode() throws {
        let json = okJSON
            .replacingOccurrences(of: #""todayStrain":11.24,"strainBucket":"moderate","assumedSleep":"fair""#,
                                  with: #""todayStrain":null,"strainBucket":null,"assumedSleep":null"#)
        guard case let .ok(r)? = try decode(json).outlook else { return XCTFail("expected ok") }
        XCTAssertNil(r.todayStrain)
        XCTAssertEqual(RecoveryOutlookFormat.basisSentence(r),
                       "Based on 18 days with similar sleep and strain.")
    }

    // MARK: Copy

    func testBasisSentenceMatchesWeb() throws {
        XCTAssertEqual(
            RecoveryOutlookFormat.basisSentence(try ready()),
            "Assuming your usual sleep (70–84% of sleep need) and today's moderate strain so far (11.2). Based on 18 days with similar sleep and strain.")
    }

    func testBasisTextCoversEveryBasis() {
        XCTAssertEqual(RecoveryOutlookFormat.basisText("sleep"), "days with similar sleep")
        XCTAssertEqual(RecoveryOutlookFormat.basisText("strain"), "days with similar strain")
        XCTAssertEqual(RecoveryOutlookFormat.basisText("overall"),
                       "of your scored days (too few similar days, so the range is wider)")
    }

    func testRangeConfidenceAndSampleNote() throws {
        let r = try ready()
        XCTAssertEqual(RecoveryOutlookFormat.range(r.headline), "55–72%")
        XCTAssertEqual(RecoveryOutlookFormat.confidence(r.headline), "medium confidence")
        XCTAssertEqual(RecoveryOutlookFormat.sampleNote(r.scenarios[1].band), "n 18")
        XCTAssertEqual(RecoveryOutlookFormat.sampleNote(r.scenarios[2].band), "n 40 (all days)")
    }

    func testLeverEffectUsesTrueMinus() throws {
        let r = try ready()
        XCTAssertEqual(RecoveryOutlookFormat.leverEffect(r.levers[0]), "typically +6 pts for you")
        XCTAssertEqual(RecoveryOutlookFormat.leverEffect(r.levers[1]), "typically −3 pts for you")
    }

    func testSubtitleNamesTargetDayAndWindow() throws {
        let subtitle = RecoveryOutlookFormat.subtitle(.ok(try ready()))
        XCTAssertTrue(subtitle.hasPrefix("For \(TrendsFormat.day("2026-12-01")) · "))
        XCTAssertTrue(subtitle.hasSuffix("from 40 scored days (2026-10-22 → 2026-11-30)"))
    }

    // MARK: Bar geometry

    func testBarSpanIsClampedAndNeverEmpty() {
        func band(_ low: Int, _ high: Int) -> RecoveryOutlook.Band {
            .init(low: low, high: high, median: low, n: 5, basis: "sleep", confidence: "low")
        }
        XCTAssertEqual(RecoveryOutlookFormat.barSpan(band(20, 80)), 0.2 ... 0.8)
        let flat = RecoveryOutlookFormat.barSpan(band(50, 50))
        XCTAssertEqual(flat.lowerBound, 0.5, accuracy: 1e-9)
        XCTAssertEqual(flat.upperBound, 0.51, accuracy: 1e-9)
        XCTAssertEqual(RecoveryOutlookFormat.barSpan(band(100, 100)), 1.0 ... 1.0)
        XCTAssertEqual(RecoveryOutlookFormat.fraction(-5), 0)
        XCTAssertEqual(RecoveryOutlookFormat.fraction(130), 1)
    }

    // MARK: Update rules (flag off, failures, day rollover)

    func testFlagOffAlwaysHidesTheCard() throws {
        let current = RecoveryOutlook.ok(try ready())
        XCTAssertNil(RecoveryOutlookUpdate.next(current: current, result: .disabled, today: "2026-11-30"))
    }

    func testFlagOffAfterAFailedRecoveryLoadStillHides() throws {
        // The outlook commits on its own; a Recovery 500 in the same refresh
        // must not keep a card the server has just switched off.
        var shown: RecoveryOutlook? = .ok(try ready())
        shown = RecoveryOutlookUpdate.next(current: shown, result: .disabled, today: "2026-11-30")
        XCTAssertNil(shown)
    }

    func testLoadedReplacesAndFailureKeepsSameDayOutlook() throws {
        let fresh = RecoveryOutlook.ok(try ready())
        XCTAssertEqual(RecoveryOutlookUpdate.next(current: nil, result: .loaded(fresh), today: "2026-11-30"), fresh)
        XCTAssertEqual(RecoveryOutlookUpdate.next(current: fresh, result: .failed, today: "2026-11-30"), fresh)
        XCTAssertNil(RecoveryOutlookUpdate.next(current: nil, result: .failed, today: "2026-11-30"))
    }

    func testFailureAfterMidnightExpiresYesterdaysOutlook() throws {
        let old = RecoveryOutlook.ok(try ready()) // computed for 2026-11-30
        XCTAssertTrue(RecoveryOutlookUpdate.isStale(old, today: "2026-12-01"))
        XCTAssertNil(RecoveryOutlookUpdate.next(current: old, result: .failed, today: "2026-12-01"))
        let insufficient = RecoveryOutlook.insufficient(scoredDays: 3, minDays: 14)
        XCTAssertFalse(RecoveryOutlookUpdate.isStale(insufficient, today: "2026-12-01"))
    }

    func testFlatFullBandStaysOnTrack() {
        let span = RecoveryOutlookFormat.barSpan(.init(low: 100, high: 100, median: 100, n: 5, basis: "sleep", confidence: "low"))
        XCTAssertLessThanOrEqual(span.upperBound, 1)
    }
}
