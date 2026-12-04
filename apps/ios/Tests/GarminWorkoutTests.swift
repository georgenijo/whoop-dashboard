import XCTest
@testable import Coach

final class GarminWorkoutTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private let baseWorkout = """
    "id":"w1","date":"2026-12-03","sport":"running","source":null,"start_local":null,"end_local":null,
    "duration_sec":3600,"strain":10.2,"avg_hr":150,"max_hr":172,"kilojoule":2000,"distance_m":10000,
    "zones":null,"hr_series":null,"profile":{"max_hr":190,"resting_hr":50},"derived":null
    """

    // MARK: Decoding tolerates absent fields

    func testOlderPayloadWithoutGarminDecodes() throws {
        let w = try decode(WorkoutDetail.self, "{\(baseWorkout)}")
        XCTAssertNil(w.garmin)
        XCTAssertTrue(w.sourceKinds.isEmpty)
        XCTAssertEqual(w.id, "w1")
    }

    func testFullGarminPayloadDecodes() throws {
        let json = """
        {\(baseWorkout),
         "sources":["whoop","garmin","bogus"],
         "garmin":{
           "activity_id":"a1","type_key":"running","distance_m":10000,"avg_hr":150,"max_hr":172,
           "avg_pace_sec_per_km":400,"avg_cadence_spm":170,"elevation_gain_m":42,
           "hr_zone_seconds":[60,600,1200,900,300],
           "extras":{"aerobic_te":4.6,"te_label":"Lactate threshold","steps":10132,"body_battery_delta":-20,
                     "training_load":null,"fastest_1k_s":331},
           "series":{"step_sec":5,"hr":[120,null,130],"speed":[2.5,2.6,2.7],"alt":null,"cad":[170,171,172],
                     "pwr":null,"dist":[0,12,25],"stride":[900,905,910]},
           "route":{"points":[[51.5,-0.12],[51.51,-0.11]],"bbox":[51.5,-0.12,51.51,-0.11]},
           "laps":[{"index":1,"start_sec":0,"duration_sec":300,"distance_m":1000,"avg_hr":150,"max_hr":160,
                    "avg_speed_mps":3.3,"elev_gain_m":4,"elev_loss_m":2,"avg_cadence_spm":172,"avg_power_w":null}],
           "session":{"feel":75,"rpe":7}
         }}
        """
        let w = try decode(WorkoutDetail.self, json)
        XCTAssertEqual(w.sourceKinds, [.whoop, .garmin]) // unknown strings are dropped
        let g = try XCTUnwrap(w.garmin)
        XCTAssertEqual(g.avgPaceSecPerKm, 400)
        XCTAssertEqual(g.hrZoneSeconds, [60, 600, 1200, 900, 300])
        XCTAssertEqual(g.extras?.aerobicTe, 4.6)
        XCTAssertEqual(g.extras?.teLabel, "Lactate threshold")
        XCTAssertNil(g.extras?.trainingLoad)
        XCTAssertEqual(g.series?.hr?.count, 3)
        XCTAssertNil(g.series?.hr?[1] ?? nil)
        XCTAssertNil(g.series?.alt)
        XCTAssertEqual(g.route?.points.count, 2)
        XCTAssertEqual(g.laps?.first?.index, 1)
        XCTAssertNil(g.laps?.first?.avgPowerW)
        XCTAssertEqual(g.session?.feel, 75)
    }

    func testMinimalGarminObjectDecodes() throws {
        let w = try decode(WorkoutDetail.self, "{\(baseWorkout),\"garmin\":{\"activity_id\":\"a1\",\"extras\":{}}}")
        let g = try XCTUnwrap(w.garmin)
        XCTAssertNil(g.series)
        XCTAssertNil(g.route)
        XCTAssertNil(g.laps)
        XCTAssertFalse(try XCTUnwrap(g.extras).hasAny)
    }

    func testMalformedGarminSectionDropsOnlyItself() throws {
        // series without step_sec, route as a string: both dropped, rest kept.
        let json = """
        {\(baseWorkout),"garmin":{"activity_id":"a1","avg_pace_sec_per_km":400,
          "series":{"hr":[1,2]},"route":"nope","laps":[{"index":1}]}}
        """
        let w = try decode(WorkoutDetail.self, json)
        let g = try XCTUnwrap(w.garmin)
        XCTAssertEqual(g.avgPaceSecPerKm, 400)
        XCTAssertNil(g.series)
        XCTAssertNil(g.route)
        XCTAssertEqual(g.laps?.count, 1)
    }

    func testGarminOfWrongTypeDoesNotBreakTheWorkout() throws {
        let w = try decode(WorkoutDetail.self, "{\(baseWorkout),\"garmin\":42}")
        XCTAssertNil(w.garmin)
        XCTAssertEqual(w.id, "w1")
    }

    func testWorkoutsPayloadSourcesOptional() throws {
        let rows = #""range_label":"30 days","total_count":1,"truncated":false,"sport_frequency":[],"zone_breakdown_recent":[],"distance_recent":[],"workouts":[{"id":"w1","date":"2026-12-03"}]"#
        let old = try decode(WorkoutsPayload.self, "{\(rows)}")
        XCTAssertNil(old.sources)
        let new = try decode(WorkoutsPayload.self, "{\(rows),\"sources\":{\"w1\":[\"whoop\",\"garmin\"],\"w2\":[\"healthkit\"]}}")
        XCTAssertEqual(WorkoutSourceKind.parse(new.sources?["w1"]), [.whoop, .garmin])
        XCTAssertEqual(WorkoutSourceKind.parse(new.sources?["w2"]), [.healthkit])
        XCTAssertEqual(WorkoutSourceKind.parse(new.sources?["missing"]), [])
    }

    func testSourceLabelsMatchWeb() {
        XCTAssertEqual(WorkoutSourceKind.whoop.label, "Whoop")
        XCTAssertEqual(WorkoutSourceKind.healthkit.label, "Apple Health")
        XCTAssertEqual(WorkoutSourceKind.garmin.label, "Garmin")
    }

    // MARK: Time, pace, feel

    func testClock() {
        XCTAssertEqual(GarminFormat.clock(331), "5:31")
        XCTAssertEqual(GarminFormat.clock(59.6), "1:00")
        XCTAssertEqual(GarminFormat.clock(3725), "1:02:05")
        XCTAssertEqual(GarminFormat.clock(nil), "—")
        XCTAssertEqual(GarminFormat.clock(-4), "0:00")
    }

    func testPaceFromSpeed() throws {
        XCTAssertEqual(try XCTUnwrap(GarminFormat.paceSecPerKm(fromSpeed: 2.5)), 400, accuracy: 0.001)
        XCTAssertNil(GarminFormat.paceSecPerKm(fromSpeed: 0.2)) // standing still
        XCTAssertNil(GarminFormat.paceSecPerKm(fromSpeed: nil))
        XCTAssertEqual(GarminFormat.pace(400), "6:40")
    }

    func testFeelLabels() {
        XCTAssertEqual(GarminFormat.feelLabel(0), "Very weak")
        XCTAssertEqual(GarminFormat.feelLabel(25), "Weak")
        XCTAssertEqual(GarminFormat.feelLabel(50), "Normal")
        XCTAssertEqual(GarminFormat.feelLabel(75), "Strong")
        XCTAssertEqual(GarminFormat.feelLabel(100), "Very strong")
        XCTAssertNil(GarminFormat.feelLabel(101))
        XCTAssertNil(GarminFormat.feelLabel(-1))
        XCTAssertNil(GarminFormat.feelLabel(nil))
    }

    func testSignedChangeUsesRealMinus() {
        XCTAssertEqual(GarminFormat.signedChange(20), "+20")
        XCTAssertEqual(GarminFormat.signedChange(-20), "−20")
        XCTAssertEqual(GarminFormat.signedChange(0.2), "0")
    }

    // MARK: Run metrics card

    private func extras(_ json: String) throws -> GarminWorkout.Extras {
        try decode(GarminWorkout.Extras.self, json)
    }

    func testMetricItemsMatchWebCard() throws {
        let e = try extras("""
        {"aerobic_te":4.6,"anaerobic_te":2.1,"te_label":"Lactate threshold",
         "aerobic_te_message":"Highly improving lactate threshold","anaerobic_te_message":null,
         "training_load":1573.4,"avg_stride_length_cm":86.9,"steps":10132,"fastest_1k_s":331,
         "fastest_mile_s":null,"fastest_5k_s":1700,"moving_duration_s":3590,"elapsed_duration_s":3700,
         "body_battery_delta":-20,"water_ml":380,"vo2max":52}
        """)
        let session = GarminWorkout.Session(feel: 75, rpe: 7)
        let items = GarminFormat.metricItems(extras: e, session: session)
        XCTAssertEqual(items.map(\.key), [
            "aerobic_te", "anaerobic_te", "training_load", "feel", "rpe", "moving", "stride", "steps",
            "fastest_1k", "fastest_5k", "body_battery", "water", "vo2max",
        ])
        func item(_ k: String) -> GarminFormat.MetricItem { items.first { $0.key == k }! }
        XCTAssertEqual(item("aerobic_te").value, "4.6")
        XCTAssertEqual(item("aerobic_te").sub, "Lactate threshold · Highly improving lactate threshold")
        XCTAssertTrue(item("aerobic_te").wide)
        XCTAssertEqual(item("anaerobic_te").sub, nil)
        XCTAssertFalse(item("anaerobic_te").wide)
        XCTAssertEqual(item("training_load").value, "1,573")
        XCTAssertEqual(item("training_load").sub, "Garmin's model, not Whoop strain")
        XCTAssertEqual(item("feel").value, "Strong")
        XCTAssertEqual(item("feel").sub, "75/100 · your rating")
        XCTAssertEqual(item("rpe").value, "7")
        XCTAssertEqual(item("rpe").unit, "/10")
        XCTAssertEqual(item("moving").value, "59:50")
        XCTAssertEqual(item("moving").sub, "1:01:40 elapsed")
        XCTAssertEqual(item("stride").value, "86.9")
        XCTAssertEqual(item("stride").unit, "cm")
        XCTAssertEqual(item("steps").value, "10,132")
        XCTAssertEqual(item("fastest_1k").value, "5:31")
        XCTAssertEqual(item("fastest_5k").value, "28:20")
        XCTAssertEqual(item("body_battery").value, "−20")
        XCTAssertEqual(item("water").value, "380")
        XCTAssertEqual(item("water").unit, "ml")
        XCTAssertEqual(item("vo2max").value, "52")
    }

    func testMissingMetricsHideTheirCells() throws {
        XCTAssertTrue(GarminFormat.metricItems(extras: nil, session: nil).isEmpty)
        let none = try extras("{}")
        XCTAssertTrue(GarminFormat.metricItems(extras: none, session: nil).isEmpty)
        let onlySteps = try extras(#"{"steps":50}"#)
        XCTAssertEqual(GarminFormat.metricItems(extras: onlySteps, session: nil).map(\.key), ["steps"])
        // Feel / RPE alone still produce cells (the card shows for a session with no extras).
        let session = GarminWorkout.Session(feel: 40, rpe: 6.5)
        let items = GarminFormat.metricItems(extras: nil, session: session)
        XCTAssertEqual(items.map(\.key), ["feel", "rpe"])
        XCTAssertEqual(items[1].value, "6.5")
    }

    func testElapsedOnlyShownWhenMeaningfullyLonger() throws {
        let close = try extras(#"{"moving_duration_s":3600,"elapsed_duration_s":3620}"#)
        XCTAssertNil(GarminFormat.metricItems(extras: close, session: nil)[0].sub)
        let long = try extras(#"{"moving_duration_s":3600,"elapsed_duration_s":3630}"#)
        XCTAssertEqual(GarminFormat.metricItems(extras: long, session: nil)[0].sub, "1:00:30 elapsed")
    }

    // MARK: Zones

    func testHasZones() {
        XCTAssertTrue(GarminFormat.hasZones([0, 10, 0, 0, 0]))
        XCTAssertFalse(GarminFormat.hasZones([0, 0, 0, 0, 0]))
        XCTAssertFalse(GarminFormat.hasZones([1, 2, 3]))
        XCTAssertFalse(GarminFormat.hasZones(nil))
    }

    // MARK: Splits

    private func lap(_ i: Int, dist: Double?, speed: Double?, hr: Double? = nil) throws -> GarminWorkout.Lap {
        let d = dist.map { "\($0)" } ?? "null"
        let s = speed.map { "\($0)" } ?? "null"
        let h = hr.map { "\($0)" } ?? "null"
        return try decode(GarminWorkout.Lap.self,
            #"{"index":\#(i),"duration_sec":300,"distance_m":\#(d),"avg_speed_mps":\#(s),"avg_hr":\#(h),"elev_gain_m":4,"elev_loss_m":2}"#)
    }

    func testSplitRowsFormatAndPickFastestRealLap() throws {
        let laps = [
            try lap(1, dist: 1000, speed: 3.0, hr: 150),
            try lap(2, dist: 1000, speed: 3.4, hr: 158),
            try lap(3, dist: 190, speed: 5.0), // cool-down tail must not win
        ]
        let rows = GarminFormat.splitRows(laps)
        XCTAssertEqual(rows.map(\.isFastest), [false, true, false])
        XCTAssertEqual(rows[0].distance, "1.00")
        XCTAssertEqual(rows[0].time, "5:00")
        XCTAssertEqual(rows[0].pace, "5:33")
        XCTAssertEqual(rows[0].hr, "150")
        XCTAssertEqual(rows[0].elevation, "+4/−2")
        XCTAssertEqual(rows[2].hr, "—")
    }

    func testSingleLapIsNeverHighlighted() throws {
        XCTAssertEqual(GarminFormat.splitRows([try lap(1, dist: 1000, speed: 3)]).map(\.isFastest), [false])
        XCTAssertTrue(GarminFormat.splitRows([]).isEmpty)
    }

    // MARK: Stream charts

    private func series(step: Double = 5, hr: [Double?]? = nil, speed: [Double?]? = nil,
                        alt: [Double?]? = nil, cad: [Double?]? = nil, stride: [Double?]? = nil) throws -> GarminWorkout.Series {
        func arr(_ a: [Double?]?) -> String {
            guard let a else { return "null" }
            return "[" + a.map { $0.map { String($0) } ?? "null" }.joined(separator: ",") + "]"
        }
        return try decode(GarminWorkout.Series.self,
            #"{"step_sec":\#(step),"hr":\#(arr(hr)),"speed":\#(arr(speed)),"alt":\#(arr(alt)),"cad":\#(arr(cad)),"stride":\#(arr(stride))}"#)
    }

    func testStrideIsMillimetresConvertedToCentimetres() throws {
        let s = try series(stride: [900, 905, 910])
        let chart = try XCTUnwrap(GarminFormat.chart(s, .stride))
        XCTAssertEqual(chart.points.map(\.value), [90, 90.5, 91])
        XCTAssertEqual(chart.channel.unit, "cm")
        XCTAssertEqual(chart.average, 90.5, accuracy: 0.001)
    }

    func testPaceIsSmoothedAndSkipsStandingStill() throws {
        // 5 s steps -> 6-sample trailing window. Constant 2.5 m/s = 400 s/km.
        let s = try series(speed: Array(repeating: 2.5, count: 8))
        let values = try XCTUnwrap(GarminFormat.channelValues(s, .pace))
        for v in values { XCTAssertEqual(try XCTUnwrap(v), 400, accuracy: 0.001) }
        let still = try series(speed: [0.1, 0.1, 0.1])
        XCTAssertTrue(try XCTUnwrap(GarminFormat.channelValues(still, .pace)).allSatisfy { $0 == nil })
        XCTAssertNil(GarminFormat.chart(still, .pace)) // < 2 usable points
    }

    func testGapsSplitSegmentsAndFlatZeroChannelIsHidden() throws {
        let s = try series(cad: [170, nil, nil, 172, 173])
        let chart = try XCTUnwrap(GarminFormat.chart(s, .cadence))
        XCTAssertEqual(chart.points.map(\.segment), [0, 1, 1])
        XCTAssertEqual(chart.points.map(\.t), [0, 15, 20])
        XCTAssertNil(GarminFormat.chart(try series(cad: [0, 0, 0]), .cadence))
        XCTAssertNil(GarminFormat.chart(try series(alt: nil), .elevation))
        XCTAssertNil(GarminFormat.chart(try series(alt: [5]), .elevation))
    }

    func testOutliersAreClippedToThePercentileDomain() throws {
        var cad: [Double?] = Array(repeating: 170, count: 98)
        cad.append(40) // dropout
        cad.append(260)
        let chart = try XCTUnwrap(GarminFormat.chart(try series(cad: cad), .cadence))
        XCTAssertGreaterThanOrEqual(chart.domain.lowerBound, 160)
        XCTAssertLessThanOrEqual(chart.domain.upperBound, 180)
        XCTAssertTrue(chart.points.allSatisfy { chart.domain.contains($0.value) })
    }

    func testHRSeriesFromGarminFeedsTheExistingCurve() throws {
        let g = try decode(GarminWorkout.self, #"{"series":{"step_sec":1,"hr":[120.4,null,131.6]}}"#)
        let hr = try XCTUnwrap(g.hrSeries)
        XCTAssertEqual(hr.intervalSec, 1)
        XCTAssertEqual(hr.startOffsetSec, 0)
        XCTAssertEqual(hr.bpm, [120, nil, 132])
        let noHr = try decode(GarminWorkout.self, #"{"series":{"step_sec":1,"hr":[null,null]}}"#)
        XCTAssertNil(noHr.hrSeries)
        XCTAssertNil(try decode(GarminWorkout.self, "{}").hrSeries)
    }

    func testAxisLabel() {
        XCTAssertEqual(GarminFormat.elapsedAxis(0), "0:00")
        XCTAssertEqual(GarminFormat.elapsedAxis(3660), "1:01")
    }

    // MARK: Route frame

    func testRouteFrameCoversTrackWithPadding() throws {
        let r = try decode(GarminWorkout.Route.self,
            #"{"points":[[51.50,-0.12],[51.52,-0.10]],"bbox":[51.50,-0.12,51.52,-0.10]}"#)
        let f = try XCTUnwrap(GarminFormat.routeFrame(r))
        XCTAssertEqual(f.centerLat, 51.51, accuracy: 1e-9)
        XCTAssertEqual(f.centerLon, -0.11, accuracy: 1e-9)
        XCTAssertEqual(f.spanLat, 0.02 * 1.35, accuracy: 1e-9)
        XCTAssertEqual(f.spanLon, 0.02 * 1.35, accuracy: 1e-9)
    }

    func testRouteFrameRejectsBadInputAndEnforcesMinimumSpan() throws {
        let bad = try decode(GarminWorkout.Route.self, #"{"points":[[95,0],[0,200]],"bbox":null}"#)
        XCTAssertNil(GarminFormat.routeFrame(bad))
        let one = try decode(GarminWorkout.Route.self, #"{"points":[[51.5,-0.1]]}"#)
        XCTAssertNil(GarminFormat.routeFrame(one))
        let tiny = try decode(GarminWorkout.Route.self, #"{"points":[[51.5,-0.1],[51.5001,-0.1001]]}"#)
        XCTAssertEqual(try XCTUnwrap(GarminFormat.routeFrame(tiny)).spanLat, 0.002, accuracy: 1e-12)
        // a malformed pair is skipped, not fatal
        let mixed = try decode(GarminWorkout.Route.self, #"{"points":[[51.5,-0.1],[1],[51.6,-0.2]]}"#)
        XCTAssertEqual(GarminFormat.validPoints(mixed).count, 2)
    }
}

final class Vo2MaxTrendTests: XCTestCase {
    private func row(_ date: String, _ sport: String, _ v: Double) -> StatsPayload.Vo2Row {
        StatsPayload.Vo2Row(date: date, sport: sport, vo2max: v)
    }

    private let statsBase = """
    "range_label":"Last 90 days","all_time":{"workouts":3,"active_seconds":null,"distance_m":null,"kilojoules":null},
    "yoy":{"year":2026,"prior_year":2025,"period_label":"x","metrics":[]},"by_sport":[],"records":[],"trend":[],
    "history_floor":null
    """

    func testStatsDecodeWithoutVo2() throws {
        let p = try JSONDecoder().decode(StatsPayload.self, from: Data("{\(statsBase)}".utf8))
        XCTAssertTrue(p.garminVo2max.isEmpty)
    }

    func testStatsDecodeWithVo2() throws {
        let json = "{\(statsBase),\"garmin_vo2max\":[{\"date\":\"2026-11-01\",\"sport\":\"running\",\"vo2max\":51.8},{\"date\":\"2026-12-01\",\"sport\":\"running\",\"vo2max\":52.4}]}"
        let p = try JSONDecoder().decode(StatsPayload.self, from: Data(json.utf8))
        XCTAssertEqual(p.garminVo2max.count, 2)
        XCTAssertEqual(p.garminVo2max.last?.vo2max, 52.4)
    }

    func testMalformedVo2DoesNotBreakStats() throws {
        let json = "{\(statsBase),\"garmin_vo2max\":\"oops\"}"
        let p = try JSONDecoder().decode(StatsPayload.self, from: Data(json.utf8))
        XCTAssertTrue(p.garminVo2max.isEmpty)
        XCTAssertEqual(p.allTime.workouts, 3)
    }

    func testRunningIsTheHeadlineSeries() {
        let rows = [row("2026-11-01", "cycling", 49), row("2026-11-01", "running", 51),
                    row("2026-12-01", "running", 52.4)]
        XCTAssertEqual(Vo2MaxFormat.sports(rows), ["running", "cycling"])
        let s = Vo2MaxFormat.summary(rows)
        XCTAssertEqual(s?.sport, "running")
        XCTAssertEqual(s?.latest.vo2max, 52.4)
        XCTAssertEqual(try XCTUnwrap(s?.delta), 1.4, accuracy: 1e-9)
    }

    func testSingleReadingHasNoDeltaAndEmptyHasNoSummary() {
        XCTAssertNil(Vo2MaxFormat.summary([row("2026-12-01", "cycling", 48)])?.delta)
        XCTAssertNil(Vo2MaxFormat.summary([]))
    }

    func testFormatting() {
        XCTAssertEqual(Vo2MaxFormat.value(52.44), "52.4")
        XCTAssertEqual(Vo2MaxFormat.deltaText(1.4), "+1.4 over range")
        XCTAssertEqual(Vo2MaxFormat.deltaText(-0.4), "−0.4 over range")
        XCTAssertEqual(Vo2MaxFormat.dayLabel("2026-12-03"), "Dec 3")
        XCTAssertEqual(Vo2MaxFormat.sportLabel("running"), "Running")
    }

    func testYDomainSpanIsMultipleOfFour() {
        let d = Vo2MaxFormat.yDomain([row("a", "running", 51.8), row("b", "running", 52.4)])
        XCTAssertEqual(d.lowerBound, 50)
        XCTAssertEqual((d.upperBound - d.lowerBound).truncatingRemainder(dividingBy: 4), 0)
        XCTAssertGreaterThanOrEqual(d.upperBound, 53.4)
    }
}
