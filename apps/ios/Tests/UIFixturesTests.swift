#if DEBUG
import XCTest
@testable import Coach

/// The offline fixtures the UI tests launch with must keep decoding through the
/// real models; a payload change that breaks them should fail here, not as a
/// blank screen in a UI run.
final class UIFixturesTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ path: String, query: [String: String] = [:],
                                      scale: Bool = false) throws -> T {
        let json = try XCTUnwrap(UIFixtures.body(for: path, query: query, scale: scale), "no fixture for \(path)")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = APIDateDecoding.strategy()
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: Offline

    /// Anything that reaches the shared session during a fixture run is
    /// refused before it leaves the device, and noted.
    func testTheOfflineGuardRefusesAndRecordsARequest() async {
        FixtureOfflineGuard.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureOfflineGuard.self]
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: URL(string: "https://offline-guard.invalid/api/log/client")!)
        request.httpMethod = "POST"
        do {
            _ = try await session.data(for: request)
            XCTFail("the request was answered")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
        XCTAssertEqual(FixtureOfflineGuard.blocked, ["POST offline-guard.invalid/api/log/client"])
        FixtureOfflineGuard.reset()
    }

    func testTheOfflineGuardLeavesOtherSchemesAlone() {
        XCTAssertTrue(FixtureOfflineGuard.canInit(with: URLRequest(url: URL(string: "https://example.invalid")!)))
        XCTAssertTrue(FixtureOfflineGuard.canInit(with: URLRequest(url: URL(string: "HTTP://example.invalid")!)))
        XCTAssertFalse(FixtureOfflineGuard.canInit(with: URLRequest(url: URL(string: "file:///tmp/x")!)))
        XCTAssertFalse(FixtureOfflineGuard.canInit(with: URLRequest(url: URL(string: "data:text/plain,x")!)))
    }

    /// The client log is answered in-process, so it has no reason to leave.
    func testTheStubbedSessionAcceptsTheClientLog() async throws {
        var request = URLRequest(url: URL(string: "https://fixture.invalid\(FixtureProtocol.clientLogPath)")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"message":"foreground"}"#.utf8)
        let (data, response) = try await UIFixtures.stubbedSession.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        XCTAssertTrue(data.isEmpty)
    }

    /// Outside a fixture run a client keeps the shared session.
    func testAClientUsesTheSharedSessionWithoutFixtures() {
        XCTAssertFalse(UIFixtures.isOn)
        XCTAssertFalse(UIFixtures.probesOn)
        XCTAssertTrue(APIClient.defaultSession === URLSession.shared)
    }

    func testEveryKeyboardCommandHasItsOwnKeyAndTitle() {
        let commands = KeyboardCommand.allCases
        XCTAssertEqual(Set(commands.map(\.key.character)).count, commands.count)
        XCTAssertEqual(commands.map(\.title), ["Today", "Coach", "Activity", "Plans", "New Chat", "Settings…"])
        XCTAssertEqual(KeyboardCommand.tabs.map(\.key.character), ["1", "2", "3", "4"])
    }

    func testDashboardFixtureDecodes() throws {
        let payload = try decode(DashboardPayload.self, "/api/ios/dashboard")
        XCTAssertEqual(payload.recoveryHero.score, 71)
        XCTAssertEqual(payload.recoveryTrend.count, 7)
    }

    func testActivityFixtureDecodes() throws {
        let payload = try decode(ActivityPayload.self, "/api/ios/activity")
        XCTAssertEqual(payload.weeks.count, 3)
        XCTAssertEqual(payload.runDistanceByWeek.count, 12)
        XCTAssertNil(payload.nextBefore)
    }

    func testCoachFixturesDecode() throws {
        let threads = try decode([ChatThread].self, "/api/threads")
        XCTAssertEqual(threads.first?.title, "Easy week plan")
        let detail = try decode(ChatThreadDetail.self, "/api/threads/1")
        XCTAssertEqual(detail.messages.count, 2)
        _ = try decode(PlansResponse.self, "/api/plans")
        let whoop = try decode(WhoopConnector.self, "/api/connectors/whoop")
        XCTAssertEqual(whoop.status, .connected)
        let devices = try decode(ConnectedDevices.self, "/api/me/devices")
        XCTAssertEqual(devices.mainDevice, "whoop", "devices are always on, and the fixture account wears a Whoop")
        let settings = try decode(InstructionSettings.self, "/api/settings")
        XCTAssertEqual(settings.distanceUnit, "mi")
    }

    // MARK: Scale fixtures (`-COACH_UI_FIXTURES scale`)

    func testScaleWorkoutsAreAnAccountsWorth() {
        let workouts = ScaleFixtures.workouts
        XCTAssertEqual(workouts.count, ScaleFixtures.workoutCount, accuracy: 60)
        XCTAssertEqual(Set(workouts.map(\.id)).count, workouts.count, "ids are unique")
        let sports = Set(workouts.map(\.sport))
        XCTAssertTrue(sports.isSuperset(of: ["running", "walking", "cycling", "soccer"]))
        XCTAssertGreaterThan(workouts.filter(\.hasRoute).count, 30)
        // About three years of history, newest first.
        XCTAssertEqual(workouts.map(\.date), workouts.map(\.date).sorted(by: >))
        XCTAssertGreaterThan(workouts.count, 800)
    }

    func testScaleFixturesAreDeterministic() {
        XCTAssertEqual(UIFixtures.body(for: "/api/ios/activity", scale: true),
                       UIFixtures.body(for: "/api/ios/activity", scale: true))
        XCTAssertEqual(UIFixtures.body(for: "/api/threads/3", scale: true),
                       UIFixtures.body(for: "/api/threads/3", scale: true))
    }

    func testScaleActivityPagesBackThroughEveryWeek() throws {
        var seen: [String] = []
        var before: String?
        var pages = 0
        repeat {
            var query = ["weeks": "6"]
            if let before { query["before"] = before }
            let page = try decode(ActivityPayload.self, "/api/ios/activity", query: query, scale: true)
            XCTAssertLessThanOrEqual(page.weeks.count, 6)
            seen += page.weeks.map(\.start)
            before = page.nextBefore
            pages += 1
        } while before != nil && pages < 200
        XCTAssertLessThan(pages, 200, "paging ends")
        XCTAssertEqual(Set(seen).count, seen.count, "no week is served twice")
        XCTAssertGreaterThan(seen.count, 140, "about three years of weeks")
        let first = try decode(ActivityPayload.self, "/api/ios/activity", scale: true)
        XCTAssertEqual(first.weeks.first?.isCurrent, true)
        XCTAssertEqual(first.runDistanceByWeek.count, 12)
        XCTAssertGreaterThan(first.year.sessions, 100)
    }

    func testScaleCoachFixturesDecode() throws {
        let threads = try decode([ChatThread].self, "/api/threads", scale: true)
        XCTAssertEqual(threads.count, ScaleFixtures.threadCount)
        let long = try decode(ChatThreadDetail.self, "/api/threads/1", scale: true)
        XCTAssertEqual(long.messages.count, 60)
        XCTAssertGreaterThan(long.messages.filter { $0.role == .assistant }.map(\.content.count).min() ?? 0, 1200)
        let dashboard = try decode(DashboardPayload.self, "/api/ios/dashboard", scale: true)
        XCTAssertEqual(dashboard.recoveryTrend.count, 30)
    }

    func testScaleRunDetailDecodesWithARoute() throws {
        let run = try XCTUnwrap(ScaleFixtures.workouts.first { $0.hasRoute })
        let detail = try decode(WorkoutDetail.self, "/api/ios/workouts/\(run.id)", scale: true)
        XCTAssertGreaterThan(detail.hrSeries?.bpm.count ?? 0, 100)
        XCTAssertEqual(detail.garmin?.route?.points.count, 400)
        // The route is in the open sea, nowhere real.
        let first = try XCTUnwrap(detail.garmin?.route?.points.first)
        XCTAssertLessThan(abs(first[0]), 0.01)
        XCTAssertLessThan(abs(first[1]), 0.01)
    }

    /// The small fixtures answer every figure's history, so no figure on
    /// Today opens onto a failure.
    func testEveryMetricHistoryRouteAnswersInTheSmallFixtures() {
        for path in ["/api/ios/recovery", "/api/ios/sleep", "/api/ios/strain", "/api/ios/steps"] {
            XCTAssertNotNil(UIFixtures.body(for: path, query: ["range": "30d"], scale: false), path)
        }
    }

    /// Every session the small Activity log lists opens its workout.
    func testEveryWorkoutInTheSmallFixturesOpens() throws {
        let sessions = try decode(ActivityPayload.self, "/api/ios/activity").weeks.flatMap(\.sessions)
        XCTAssertEqual(sessions.count, 6)
        for session in sessions {
            let detail = try decode(WorkoutDetail.self, "/api/ios/workouts/\(session.id)")
            XCTAssertEqual(detail.sport, session.sport, session.id)
        }
        XCTAssertNil(UIFixtures.body(for: "/api/ios/workouts/no-such-workout", scale: false))
    }

    /// No failure is staged unless a run asks for one.
    func testNoLoadFailureIsStagedByDefault() {
        XCTAssertNil(UIFixtures.loadFailure(for: "/api/ios/dashboard", method: "GET"))
    }

    func testUnknownRoutesAre404() {
        XCTAssertNil(UIFixtures.body(for: "/api/nope"))
    }
}
#endif
