import SwiftUI
import XCTest
import UserNotifications
@testable import Coach

final class CoachRefineTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)!
    }

    private func thread(_ id: Int, _ title: String?, _ updated: String, preview: String? = nil) -> ChatThread {
        ChatThread(id: id, title: title, updatedAt: date(updated), messageCount: 2, lastPreview: preview)
    }

    // MARK: Thread list

    func testThreadsAreGroupedUnderDayHeadingsNewestFirst() {
        let now = date("2026-11-14T15:00:00Z")
        let sections = ThreadSections.sections([
            thread(1, "Today A", "2026-11-14T08:00:00Z"),
            thread(2, "Yesterday", "2026-11-13T23:30:00Z"),
            thread(3, "Three days", "2026-11-11T10:00:00Z"),
            thread(4, "Old", "2026-10-01T10:00:00Z"),
            thread(5, "Today B", "2026-11-14T12:00:00Z"),
            thread(6, "Three weeks", "2026-10-24T10:00:00Z"),
        ], now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.bucket), [.today, .yesterday, .previousWeek, .previousMonth, .older],
                       "only headings that have a conversation, in order")
        XCTAssertEqual(sections.map { $0.threads.map(\.id) }, [[5, 1], [2], [3], [6], [4]], "newest first in each")
        XCTAssertEqual(sections.map(\.bucket.title),
                       ["Today", "Yesterday", "Previous 7 days", "Previous 30 days", "Older"])
    }

    func testThreadHeadingsTurnOverOnCalendarDays() {
        let now = date("2026-11-14T00:30:00Z")
        func bucket(_ iso: String) -> ThreadSections.Bucket {
            ThreadSections.bucket(for: date(iso), now: now, calendar: calendar)
        }
        XCTAssertEqual(bucket("2026-11-14T00:05:00Z"), .today)
        XCTAssertEqual(bucket("2026-11-13T23:55:00Z"), .yesterday, "35 minutes ago, but the day before")
        XCTAssertEqual(bucket("2026-11-12T23:59:00Z"), .previousWeek)
        XCTAssertEqual(bucket("2026-11-07T00:00:00Z"), .previousWeek, "seven days back is still the week")
        XCTAssertEqual(bucket("2026-11-06T23:59:00Z"), .previousMonth)
        XCTAssertEqual(bucket("2026-10-15T12:00:00Z"), .previousMonth, "thirty days back")
        XCTAssertEqual(bucket("2026-10-14T12:00:00Z"), .older)
        XCTAssertEqual(bucket("2026-11-15T09:00:00Z"), .today, "a clock that runs ahead is not a new heading")
        XCTAssertTrue(ThreadSections.sections([], now: now, calendar: calendar).isEmpty)
    }

    func testPlainPreviewIsOneLineWithoutMarkdown() {
        XCTAssertEqual(
            ThreadListLogic.plainPreview("## Sleep\n\n- You slept **6.1 h** against a need of `8.4`.\n| a | b |\n|---|---|"),
            "Sleep You slept 6.1 h against a need of 8.4.")
        XCTAssertEqual(ThreadListLogic.plainPreview("> See [your plan](https://example.com/p) and *rest*."),
                       "See your plan and rest.")
        XCTAssertEqual(ThreadListLogic.plainPreview("Use query_sleep and 3 * 4 reps"), "Use query_sleep and 3 * 4 reps",
                       "an underscore inside a word and a lone asterisk are not emphasis")
        XCTAssertNil(ThreadListLogic.plainPreview("  \n```\n"))
        XCTAssertNil(ThreadListLogic.plainPreview(nil))
        let long = String(repeating: "word ", count: 400)
        XCTAssertLessThanOrEqual(ThreadListLogic.plainPreview(long)?.count ?? 0, ThreadListLogic.previewCharacters * 4)
    }

    func testSearchUsesThePreparedPreviews() {
        let threads = [thread(1, "Leg day", "2026-11-13T08:00:00Z", preview: "Back **squat** 5x5")]
        let previews = ThreadListLogic.previews(threads)
        XCTAssertEqual(previews[1], "Back squat 5x5")
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "squat 5", previews: previews).map(\.id), [1])
        XCTAssertTrue(ThreadListLogic.filter(threads, query: "squat", previews: [:]).isEmpty,
                      "a prepared table is the whole truth: nothing is worked out again")
    }

    func testSearchMatchesTitleAndPreviewIgnoringCaseAndAccents() {
        let threads = [
            thread(1, "Should I deload this week?", "2026-11-14T08:00:00Z", preview: "Not yet. HRV is steady."),
            thread(2, "Leg day plan", "2026-11-13T08:00:00Z", preview: "Back squat 5x5, then RDLs"),
            thread(3, nil, "2026-11-12T08:00:00Z", preview: "Café stop before the run"),
        ]
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "DELOAD").map(\.id), [1])
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "squat").map(\.id), [2])
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "cafe").map(\.id), [3])
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "  ").map(\.id), [1, 2, 3])
        XCTAssertTrue(ThreadListLogic.filter(threads, query: "zzz").isEmpty)
    }

    func testUntitledThreadsMatchTheirDisplayTitle() {
        let threads = [thread(1, nil, "2026-11-14T08:00:00Z")]
        XCTAssertEqual(ThreadListLogic.filter(threads, query: "untitled").map(\.id), [1])
    }

    @MainActor
    func testRowStateReflectsInFlightTurn() {
        let store = ChatInFlightStore()
        store.inFlight[7] = ChatInFlightTurn(baselineMessageId: 3, pendingText: "  Should I play Thursday?  ")
        store.inFlight[8] = ChatInFlightTurn(baselineMessageId: nil)
        XCTAssertEqual(ThreadListLogic.rowState(for: 1, inFlight: store.inFlight), .idle)
        XCTAssertEqual(
            ThreadListLogic.rowState(for: 7, inFlight: store.inFlight),
            .replying(question: "Should I play Thursday?")
        )
        XCTAssertEqual(ThreadListLogic.rowState(for: 8, inFlight: store.inFlight), .replying(question: nil))
    }

    // MARK: Pane layout

    func testListRowsStopAtTheFoldOnlyWhenThePaneEndsInIt() {
        let hinge: ClosedRange<CGFloat> = 455 ... 495
        XCTAssertEqual(CoachSidebarLayout.listTrailingInset(listWidth: 495, hinge: hinge), 40)
        XCTAssertEqual(CoachSidebarLayout.listTrailingInset(listWidth: 400, hinge: hinge), 0)
        XCTAssertEqual(CoachSidebarLayout.listTrailingInset(listWidth: 560, hinge: hinge), 0)
        XCTAssertEqual(CoachSidebarLayout.listTrailingInset(listWidth: 495, hinge: nil), 0)
    }

    func testSideRailDropsTheBottomInset() {
        XCTAssertTrue(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 104), regularWidth: false))
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0), regularWidth: false))
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59), regularWidth: false))
        XCTAssertTrue(ChatLayoutRules.hasSideRail(insets: EdgeInsets(), regularWidth: true))
        // The Duo cover display reports about 43 pt below the composer with its bars on the rail.
        XCTAssertTrue(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 0, leading: 0, bottom: 43, trailing: 104), regularWidth: false))
        // A floating tab bar along the bottom keeps its inset so the composer sits above it.
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 24, leading: 0, bottom: 83, trailing: 0), regularWidth: true))
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 0, leading: 0, bottom: 70, trailing: 104), regularWidth: false))
        // iPad's short bottom inset is the home indicator, not a rail.
        XCTAssertFalse(ChatLayoutRules.hasSideRail(insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), regularWidth: true, isPad: true))
    }

    // MARK: Plans

    private func plan(
        title: String = "Upper/lower split",
        author: WorkoutPlan.Author = .coach,
        days: [WorkoutPlan.Day]
    ) -> WorkoutPlan {
        WorkoutPlan(
            id: 1, title: title, tag: "strength", description: nil, createdBy: author, isActive: true,
            plan: .init(days: days, why: nil), recoveryContext: nil,
            createdAt: "2026-11-02T08:00:00.000Z", updatedAt: "2026-11-09T08:00:00.000Z"
        )
    }

    private func day(_ name: String, _ intensity: WorkoutPlan.Intensity, exercises: Int) -> WorkoutPlan.Day {
        .init(name: name, focus: nil, intensity: intensity, exercises: (0..<exercises).map {
            .init(name: "Lift \($0)", scheme: "3x8", note: nil)
        })
    }

    func testRestDaysAreNotNumbered() {
        let days = [day("Push", .hard, exercises: 3), day("Rest", .rest, exercises: 0),
                    day("Pull", .moderate, exercises: 2), day("Walk", .reduced, exercises: 0)]
        XCTAssertEqual(PlansPresentation.sessionNumbers(days), [1, nil, 2, nil])
        let p = plan(days: days)
        XCTAssertEqual(PlansPresentation.sessionCount(p), 2)
        XCTAssertEqual(PlansPresentation.countText(p), "2 sessions")
    }

    func testSavedMetaAndProvenance() {
        let p = plan(days: [day("Push", .hard, exercises: 1)])
        XCTAssertEqual(PlansPresentation.countText(p), "1 session")
        XCTAssertTrue(PlansPresentation.savedMeta(p).hasPrefix("1 session, by Coach, updated "))
        let provenance = try? XCTUnwrap(PlansPresentation.provenance(p))
        XCTAssertTrue(provenance?.hasPrefix("Made by Coach on ") == true)
        XCTAssertTrue(provenance?.contains("updated") == true)
        XCTAssertNil(PlansPresentation.authorText(.unknown))
    }

    func testWeekdaysAreNamedNotInitials() throws {
        let tue = try XCTUnwrap(PlansPresentation.dayParts("2026-11-10"))
        let thu = try XCTUnwrap(PlansPresentation.dayParts("2026-11-12"))
        XCTAssertEqual(tue.weekday, "Tue")
        XCTAssertEqual(thu.weekday, "Thu")
        XCTAssertEqual(tue.day, "Nov 10")
        XCTAssertNil(PlansPresentation.dayParts("garbage"))
    }

    func testExerciseSummaryTruncates() {
        let d = day("Push", .hard, exercises: 6)
        XCTAssertEqual(PlansPresentation.exerciseSummary(d, limit: 4), "Lift 0, Lift 1, Lift 2, Lift 3 +2")
        XCTAssertEqual(PlansPresentation.exerciseSummary(day("Two", .hard, exercises: 2)), "Lift 0, Lift 1")
    }

    func testPercentFormatting() {
        XCTAssertEqual(PlansPresentation.percent(47.6), "48%")
        XCTAssertEqual(PlansPresentation.signedPercent(18), "+18%")
        XCTAssertEqual(PlansPresentation.signedPercent(-4.2), "-4%")
    }

    func testRecoveryBandsMapToThemeNotNeonHex() {
        XCTAssertEqual(RecoveryBand(score: 20).ruleLabel, "Low")
        XCTAssertEqual(RecoveryBand(score: 48).range, "34–66%")
        XCTAssertEqual(RecoveryBand(serverBand: "high", score: 10), .high)
    }

    // MARK: Settings

    func testInstructionsPreviewCollapsesAndTruncates() {
        XCTAssertNil(SettingsFormat.instructionsPreview("  \n "))
        XCTAssertEqual(SettingsFormat.instructionsPreview("I play soccer.\n\nKeep it short."), "“I play soccer. Keep it short.”")
        let long = String(repeating: "word ", count: 40)
        let preview = SettingsFormat.instructionsPreview(long, limit: 20)
        XCTAssertEqual(preview?.hasSuffix("…”"), true)
        XCTAssertLessThanOrEqual(preview?.count ?? 99, 24)
    }

    func testSyncTimeNamesTodayAndYesterday() {
        let now = date("2026-11-14T15:00:00Z")
        XCTAssertTrue(SettingsFormat.syncTime(date("2026-11-14T08:21:00Z"), now: now, calendar: calendar).hasPrefix("Today "))
        XCTAssertTrue(SettingsFormat.syncTime(date("2026-11-13T18:40:00Z"), now: now, calendar: calendar).hasPrefix("Yesterday "))
        XCTAssertFalse(SettingsFormat.syncTime(date("2026-11-01T18:40:00Z"), now: now, calendar: calendar).contains("Today"))
    }

    func testModelLabelAndNotificationState() {
        XCTAssertEqual(SettingsFormat.modelLabel(model: "Sonnet 5.5", effort: "Medium"), "Sonnet 5.5, Medium")
        XCTAssertEqual(SettingsFormat.modelLabel(model: "Sonnet 5.5", effort: nil), "Sonnet 5.5")
        XCTAssertEqual(SettingsFormat.NotificationState(.authorized), .enabled)
        XCTAssertEqual(SettingsFormat.NotificationState(.denied), .disabled)
        XCTAssertEqual(SettingsFormat.NotificationState(.notDetermined), .notAsked)
    }

    // MARK: Answer blocks

    func testMetricStripColumnsFollowWidthAndTypeSize() {
        XCTAssertEqual(MetricStripColumns.count(width: 640, metrics: 4, accessibilitySize: false), 4)
        XCTAssertEqual(MetricStripColumns.count(width: 356, metrics: 4, accessibilitySize: false), 2)
        XCTAssertEqual(MetricStripColumns.count(width: 640, metrics: 2, accessibilitySize: false), 2)
        XCTAssertEqual(MetricStripColumns.count(width: 640, metrics: 4, accessibilitySize: true), 1)
        XCTAssertEqual(MetricStripColumns.count(width: 10, metrics: 4, accessibilitySize: false), 1)
        XCTAssertEqual(MetricStripColumns.count(width: 450, metrics: 4, accessibilitySize: false), 2, "no orphan cell in a 3+1 grid")
        XCTAssertEqual(MetricStripColumns.count(width: 450, metrics: 6, accessibilitySize: false), 3)
    }

    // MARK: Review follow-ups

    func testRestDaysWithExercisesStayExpandable() {
        let stretching = day("Rest", .rest, exercises: 2)
        let empty = day("Rest", .rest, exercises: 0)
        XCTAssertTrue(PlansPresentation.hasDetails(stretching))
        XCTAssertFalse(PlansPresentation.hasDetails(empty))
        XCTAssertEqual(PlansPresentation.sessionNumbers([stretching, day("Push", .hard, exercises: 1)]), [nil, 1],
                       "numbering is independent of expandability")
    }
}
