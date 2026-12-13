import SwiftUI
import XCTest
@testable import Coach

/// Deterministic CPU microbenchmarks for the app's hot render and layout paths.
/// Run with:
///   xcodebuild test -scheme Coach -destination 'id=<sim>' -only-testing CoachTests/PerformanceBenchmarksTests
final class PerformanceBenchmarksTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }
    private var context: TodayCopyContext { TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar) }

    private func key(daysAgo: Int) -> String {
        ChartDate.key(calendar.date(byAdding: .day, value: -daysAgo, to: now)!)
    }

    private func make30DayTrend(base: Double, amp: Double) -> [TrendPoint] {
        (0..<30).map { i in
            let v = base + sin(Double(i) * 0.5) * amp
            return TrendPoint(date: key(daysAgo: 29 - i), raw: v, ma7: nil, ma30: nil)
        }
    }

    private func make30DaySleep() -> [SleepPayload.DurationPoint] {
        (0..<30).map { i in
            let v = 7.2 + cos(Double(i) * 0.4) * 1.1
            return SleepPayload.DurationPoint(date: key(daysAgo: 29 - i), rawHours: v, ma7: nil)
        }
    }

    @discardableResult
    private func bench(_ name: String, iterations: Int, _ body: () -> Void) -> Double {
        // Warmup
        body()
        let start = CACurrentMediaTime()
        for _ in 0..<iterations {
            body()
        }
        let elapsedMs = (CACurrentMediaTime() - start) * 1000.0
        let perCallMs = elapsedMs / Double(iterations)
        print(String(format: "BENCH %-42s total=%7.2f ms  per_call=%6.3f ms  (n=%d)", (name as NSString).utf8String!, elapsedMs, perCallMs, iterations))
        return perCallMs
    }

    func testAllMicrobenchmarks() throws {
        let trend = make30DayTrend(base: 64, amp: 22)
        let sleep = make30DaySleep()
        let strain = make30DayTrend(base: 11.5, amp: 4.5)
        let range = TodayRangeData(sleep: sleep, strain: strain)
        let facts = TodayFacts(score: 71, scoreDate: now, isFallback: false, recoveryAverage: 64,
                               sleepHours: 7.6, sleepNeedHours: 7.8, hrv: 64, hrvChange: 3, hrvAverage: 61,
                               rhr: 52, rhrChange: -1, rhrAverage: 53, strain: 12.4, strainDay: now,
                               hasBrief: true, stepsToday: 6240, stepsYesterday: 9120)
        let pane = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), isRegular: false)
        let baseLayout = LandformShape.Layout.pane(pane, frame: pane.size)

        // 1. Today 3-way range series build (runs during TodayScreen.body)
        let rangeSeriesMs = bench("today_range_series_build_1x", iterations: 40) {
            let rec = TodayLandform.recovery(trend: trend, facts: facts, now: now, context: context)
            let others = TodayLandform.others(range, now: now, context: context)
            _ = TodayLandform.ground(recovery: rec, others: others)
        }
        XCTAssertLessThan(rangeSeriesMs, 5.0, "today_range_series_build_1x regressed past 5 ms")

        // 2. Three-ridge LandformShape.make + areaPath + ridgePath (per-frame landform geometry)
        let recSeries = TodayLandform.recovery(trend: trend, facts: facts, now: now, context: context)
        let otherSeries = TodayLandform.others(range, now: now, context: context)
        let ground = try XCTUnwrap(TodayLandform.ground(recovery: recSeries, others: otherSeries))

        bench("landform_3ridge_shapes_and_lines", iterations: 40) {
            let front = LandformShape.make(samples: ground.front.samples, days: TodayLandform.days, average: nil,
                                           layout: baseLayout.ridge(depth: 0), sigma: LandformShape.Sigma.month)!
            let behind = ground.behind.enumerated().compactMap { idx, s in
                LandformShape.make(samples: s.samples, days: TodayLandform.days, average: nil,
                                   layout: baseLayout.ridge(depth: idx + 1), sigma: LandformShape.Sigma.month)
            }
            _ = front.areaPath()
            for shape in behind {
                _ = shape.areaPath()
                _ = shape.ridgePath()
            }
        }

        // 3. CalendarDay.format (called per workout/week in ActivityLogBuilder)
        let sampleDay = try XCTUnwrap(CalendarDay(key: "2026-12-07"))
        let en = Locale(identifier: "en_US")
        let calFmtMs = bench("calendar_day_format_100x", iterations: 20) {
            for _ in 0..<100 {
                _ = sampleDay.weekdayShort(en)
                _ = sampleDay.monthDayLong(en)
                _ = sampleDay.dayNumber(en)
            }
        }
        XCTAssertLessThan(calFmtMs, 5.0, "calendar_day_format_100x regressed past 5 ms")

        // 4. ActivityLogBuilder.build on ScaleFixtures (first 24 weeks = ~140 workouts) across all 4 lenses
        let decoder = JSONDecoder()
        let actJSON = ScaleFixtures.activity(weeks: 24, before: nil)
        let payload = try decoder.decode(ActivityPayload.self, from: Data(actJSON.utf8))
        let actCtx = ActivityLogBuilder.Context(units: ActivityUnits(serverValue: "mi", locale: en), locale: en)
        bench("activity_log_build_4_lenses_24w", iterations: 10) {
            for lens in ActivityLens.allCases {
                _ = ActivityLogBuilder.build(
                    weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek,
                    stepsByWeek: payload.stepsByWeek, records: payload.records,
                    year: payload.year, today: payload.today, lens: lens, context: actCtx)
            }
        }

        // 5. MarkdownBlock.parse + inline on a long scale Coach message
        let longReply = """
        # What the last few weeks show

        Your **recovery** has averaged **64%** across 28 scored days, with HRV steady at `64.2 ms` and resting HR at **52 bpm**.

        - Easy aerobic runs kept strain near 11.4 without pushing recovery into the yellow band.
        - On the two nights under 6.5 hours of sleep, recovery dropped by an average of 14 points.
        - Keeping cadence near 176 spm on hills reduced late-run cardiac drift.

        | Metric | 7-day avg | 30-day avg | Trend |
        |---|---|---|---|
        | Recovery | 68% | 64% | Up |
        | Sleep | 7.6 h | 7.3 h | Up |
        | HRV | 66 ms | 62 ms | Steady |

        Keep tomorrow easy (35-45 min Zone 2) and check *resting HR* on waking.
        """
        bench("markdown_parse_and_inline_20x", iterations: 20) {
            for _ in 0..<20 {
                let blocks = MarkdownBlock.parse(longReply)
                for b in blocks {
                    switch b {
                    case .heading(_, let t), .paragraph(let t), .quote(let t):
                        _ = MarkdownView.inline(t, emphasis: Theme.Palette.ink)
                    case .bulletList(let items), .orderedList(let items):
                        for item in items { _ = MarkdownView.inline(item, emphasis: Theme.Palette.ink) }
                    default: break
                    }
                }
            }
        }

        // 6. MarginRow.figureColumn + TypeRole font metrics
        let figures: [MarginRow.Figure] = [
            .value("7.6", unit: "h"), .value("64", unit: "ms"), .value("52", unit: "bpm"),
            .value("12.4"), .value("6,240"), .value("2,140", unit: "kcal"),
        ]
        bench("margin_figure_column_and_fonts_50x", iterations: 20) {
            for _ in 0..<50 {
                _ = MarginRow.figureColumn(for: figures, base: 96, rowWidth: 354, dynamicTypeSize: .large)
                _ = MarginRow.dayCapOffset(.large)
                _ = Theme.TypeRole.rowLabel.extraLeading(.large)
                _ = Theme.TypeRole.rowFigure.extraLeading(.large)
            }
        }

        // 7. ThreadSections + ThreadListLogic.filter (35 threads, runs on Coach drawer/sidebar redraw)
        let threadsData = Data(ScaleFixtures.threads.utf8)
        let apiDecoder = JSONDecoder()
        apiDecoder.dateDecodingStrategy = APIDateDecoding.strategy()
        let threads = try apiDecoder.decode([ChatThread].self, from: threadsData)
        let threadSecMs = bench("thread_sections_35_threads_20x", iterations: 20) {
            for _ in 0..<20 {
                let visible = ThreadListLogic.filter(threads, query: "", previews: nil)
                _ = ThreadSections.sections(visible, now: now, calendar: calendar)
            }
        }
        XCTAssertLessThan(threadSecMs, 5.0, "thread_sections_35_threads_20x regressed past 5 ms")

        // 8. FuelCopy.time + parseInstant (meal timestamps on Fuel screen)
        let isoSamples = [
            "2026-12-07T08:15:00.123Z", "2026-12-07T12:45:00Z",
            "2026-12-07T15:30:12.500Z", "2026-12-07T19:20:00Z",
        ]
        let fuelTimeMs = bench("fuel_copy_time_and_parse_50x", iterations: 20) {
            for _ in 0..<50 {
                for iso in isoSamples {
                    _ = FuelCopy.time(iso, context: context)
                }
            }
        }
        XCTAssertLessThan(fuelTimeMs, 10.0, "fuel_copy_time_and_parse_50x regressed past 10 ms")

        // 9. TodayFacts(payload:now:) (rebuilt on Today tab switch & day stepping)
        let dashPayload = try apiDecoder.decode(DashboardPayload.self, from: Data(ScaleFixtures.dashboard.utf8))
        let todayFactsMs = bench("today_facts_from_payload_20x", iterations: 20) {
            for _ in 0..<20 {
                _ = TodayFacts(payload: dashPayload, now: now, calendar: calendar)
            }
        }
        XCTAssertLessThan(todayFactsMs, 5.0, "today_facts_from_payload_20x regressed past 5 ms")
    }
}
