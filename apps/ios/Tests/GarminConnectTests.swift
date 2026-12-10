import XCTest
@testable import Coach

// Garmin Connect (workouts to your watch): the status and error decoding, the
// words on the Settings row, the page's state machine (against a fake server)
// and the requests the service sends (against a stubbed URL session).

// MARK: - Decoding and presentation

final class GarminConnectDecodingTests: XCTestCase {
    private func state(_ json: String) throws -> GarminConnectState {
        try JSONDecoder().decode(GarminConnectState.self, from: Data(json.utf8))
    }

    func testDecodesEachStatusTheRouteAnswers() throws {
        XCTAssertEqual(try state(#"{"provider":"garmin_connect","status":"connected","mfa_pending":false}"#),
                       GarminConnectState(status: .connected))
        XCTAssertEqual(try state(#"{"provider":"garmin_connect","status":"needs_reconnect","mfa_pending":false}"#).status,
                       .needsReconnect)
        XCTAssertEqual(try state(#"{"provider":"garmin_connect","status":"disconnected","mfa_pending":true}"#),
                       GarminConnectState(status: .disconnected, mfaPending: true))
    }

    func testAnUnknownOrMissingStatusReadsAsNotConnected() throws {
        XCTAssertEqual(try state(#"{"status":"something_new"}"#), GarminConnectState(status: .disconnected))
        XCTAssertEqual(try state(#"{}"#), GarminConnectState(status: .disconnected))
    }

    func testFailureParsesTheServersErrorBody() {
        let body = Data(#"{"error":"rate_limited","message":"Wait ten minutes.","retry_after_s":600}"#.utf8)
        let failure = GarminConnectFailure.parse(status: 429, data: body)
        XCTAssertEqual(failure.code, "rate_limited")
        XCTAssertEqual(failure.retryAfterSeconds, 600)
        XCTAssertEqual(failure.text, "Wait ten minutes.")
    }

    func testFailureFallsBackToOurWordsWithoutAMessage() {
        let failure = GarminConnectFailure.parse(status: 410, data: Data(#"{"error":"mfa_expired"}"#.utf8))
        XCTAssertEqual(failure.text, GarminConnectFailure.fallback["mfa_expired"])
        // A body that isn't ours still says something, and never crashes.
        let html = GarminConnectFailure.parse(status: 502, data: Data("<html>Bad gateway</html>".utf8))
        XCTAssertEqual(html.code, "http_502")
        XCTAssertFalse(html.text.isEmpty)
        // A blank message is not shown.
        let blank = GarminConnectFailure.parse(status: 400, data: Data(#"{"error":"invalid_input","message":"  "}"#.utf8))
        XCTAssertEqual(blank.text, GarminConnectFailure.fallback["invalid_input"])
    }

    func testEveryCodeTheRouteCanSendHasWordsOfOurOwn() {
        for code in ["invalid_input", "invalid_credentials", "account_locked", "rate_limited", "blocked",
                     "mfa_invalid", "mfa_expired", "unreachable", "network"] {
            XCTAssertNotNil(GarminConnectFailure.fallback[code], code)
        }
    }

    func testScheduledWorkoutsDecodeAndNameTheirDelivery() throws {
        let json = #"""
        {"from":"2026-12-07","to":"2027-01-04","rows":[
          {"id":1,"date":"2026-12-09","name":"Easy 5k","sport":"running","plan_id":null,"delivery_state":"sent","sent_to_device":true,"sent_at":"2026-12-07T10:00:00Z","last_error":null,"workout":{}},
          {"id":2,"date":"2026-12-10","name":"Intervals","delivery_state":"scheduled","sent_to_device":false},
          {"id":3,"date":"2026-12-11","name":"Long run","delivery_state":"failed","sent_to_device":false,"last_error":"x"},
          {"id":4,"date":"2026-12-12","name":"Tempo","delivery_state":"created"},
          {"name":"No id"}
        ]}
        """#
        struct Rows: Decodable { let rows: [Lossy<GarminScheduledWorkout>] }
        let rows = try JSONDecoder().decode(Rows.self, from: Data(json.utf8)).rows.compactMap(\.value)
        XCTAssertEqual(rows.map(\.id), [1, 2, 3, 4], "a malformed row drops itself only")
        XCTAssertEqual(rows.map(\.deliveryText),
                       ["On your watch", "On your Garmin calendar", "Couldn’t send", "Saved to Garmin"])
        XCTAssertEqual(rows.map(\.isFailed), [false, false, true, false])
        XCTAssertEqual(GarminScheduledWorkout(id: 9, date: "2026-12-09", name: "n", deliveryState: "pending").deliveryText,
                       "Waiting to send")
    }
}

final class GarminConnectPresentationTests: XCTestCase {
    func testTheRowSaysConnectedReconnectNeededOrNotConnected() {
        XCTAssertEqual(GarminConnectPresentation.value(.connected), "Connected")
        XCTAssertEqual(GarminConnectPresentation.value(.needsReconnect), "Reconnect needed")
        XCTAssertEqual(GarminConnectPresentation.value(.disconnected), "Not connected")
        XCTAssertNil(GarminConnectPresentation.value(nil), "no value until the status is known")
    }

    func testTheRowIsNamedForTheServiceAndWhatItDoes() {
        XCTAssertEqual(GarminConnectPresentation.rowTitle, "Garmin Connect")
        XCTAssertEqual(GarminConnectPresentation.rowDetail, "Workouts to your watch")
    }

    func testTheSignInButtonSaysReconnectWhenTheSavedSignInLapsed() {
        XCTAssertEqual(GarminConnectPresentation.signInTitle(.disconnected, working: false), "Connect Garmin Connect")
        XCTAssertEqual(GarminConnectPresentation.signInTitle(.needsReconnect, working: false), "Reconnect Garmin Connect")
        XCTAssertEqual(GarminConnectPresentation.signInTitle(.needsReconnect, working: true), "Signing in…")
    }

    func testThePageExplainsThePasswordIsNotStored() {
        XCTAssertTrue(GarminConnectPresentation.explanation.contains("never stored"))
        XCTAssertTrue(GarminConnectPresentation.explanation.contains("your watch"))
    }

    func testAScheduledDayReadsAsAShortDate() {
        XCTAssertEqual(GarminConnectPresentation.day("2026-12-09"),
                       DevicesPresentation.shortDate("2026-12-09"))
        XCTAssertEqual(GarminConnectPresentation.day("soon"), "soon")
    }

    func testTheSettingsRowIsOnTheSummaryAndStartsUnknown() {
        XCTAssertNil(SettingsSummary(version: "1").garminConnect)
    }
}

// MARK: - State machine

/// A server that answers from a script and records what it was asked.
private final class FakeGarminServer: GarminConnectServing {
    var current = GarminConnectState(status: .disconnected)
    var stateError: Error?
    var signInResult: Result<GarminConnectProgress, Error> = .success(.connected)
    var codeResult: Result<GarminConnectProgress, Error> = .success(.connected)
    var disconnectError: Error?
    var rows: [GarminScheduledWorkout] = []
    var upcomingError: Error?

    private(set) var signIns: [(email: String, password: String)] = []
    private(set) var codes: [String] = []
    private(set) var disconnects = 0

    func state() async throws -> GarminConnectState {
        if let stateError { throw stateError }
        return current
    }

    func signIn(email: String, password: String) async throws -> GarminConnectProgress {
        signIns.append((email, password))
        let result = try signInResult.get()
        current = result == .connected
            ? GarminConnectState(status: .connected)
            : GarminConnectState(status: current.status, mfaPending: true)
        return result
    }

    func submit(code: String) async throws -> GarminConnectProgress {
        codes.append(code)
        let result = try codeResult.get()
        if result == .connected { current = GarminConnectState(status: .connected) }
        return result
    }

    func disconnect() async throws {
        disconnects += 1
        if let disconnectError { throw disconnectError }
        current = GarminConnectState(status: .disconnected)
    }

    func upcoming() async throws -> [GarminScheduledWorkout] {
        if let upcomingError { throw upcomingError }
        return rows
    }
}

private func failure(_ code: String, _ message: String? = nil) -> GarminConnectFailure {
    GarminConnectFailure(code: code, message: message, retryAfterSeconds: nil)
}

@MainActor
final class GarminConnectModelTests: XCTestCase {
    private func make(_ server: FakeGarminServer) -> GarminConnectModel {
        GarminConnectModel(service: server)
    }

    func testLoadsTheStatusAndOffersTheEmailStep() async {
        let server = FakeGarminServer()
        let model = make(server)
        XCTAssertEqual(model.load, .loading)
        await model.refresh()
        XCTAssertEqual(model.load, .loaded)
        XCTAssertEqual(model.status, .disconnected)
        XCTAssertEqual(model.step, .credentials)
    }

    func testAFailedFirstLoadIsRetryable() async {
        let server = FakeGarminServer()
        server.stateError = URLError(.notConnectedToInternet)
        let model = make(server)
        await model.refresh()
        XCTAssertEqual(model.load, .failed)
        server.stateError = nil
        await model.refresh()
        XCTAssertEqual(model.load, .loaded)
    }

    func testAFailedReloadKeepsWhatWasShown() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .connected)
        let model = make(server)
        await model.refresh()
        server.stateError = URLError(.timedOut)
        await model.refresh()
        XCTAssertEqual(model.load, .loaded)
        XCTAssertEqual(model.status, .connected)
    }

    func testAPendingSignInOpensOnTheCodeStep() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .disconnected, mfaPending: true)
        let model = make(server)
        await model.refresh()
        XCTAssertEqual(model.step, .code)
    }

    func testSignInNeedsAnEmailAndAPassword() {
        let model = make(FakeGarminServer())
        XCTAssertFalse(model.canSignIn)
        model.email = "a@b.co"
        XCTAssertFalse(model.canSignIn)
        model.password = "pw"
        XCTAssertTrue(model.canSignIn)
        model.email = "   "
        XCTAssertFalse(model.canSignIn)
    }

    func testSignInSendsTheTrimmedEmailOnceAndNeverKeepsThePassword() async {
        let server = FakeGarminServer()
        let model = make(server)
        model.email = "  runner@example.com \n"
        model.password = "hunter2"
        await model.signIn()
        XCTAssertEqual(server.signIns.count, 1)
        XCTAssertEqual(server.signIns[0].email, "runner@example.com")
        XCTAssertEqual(server.signIns[0].password, "hunter2")
        XCTAssertEqual(model.password, "", "the password is gone once the request starts")
        XCTAssertEqual(model.email, "", "and the email once connected")
        XCTAssertEqual(model.status, .connected)
        XCTAssertEqual(model.message, GarminConnectPresentation.connectedMessage)
        XCTAssertFalse(model.messageIsError)
        XCTAssertFalse(model.working)
    }

    func testAWrongPasswordShowsTheServersWordsAndStillClearsThePassword() async {
        let server = FakeGarminServer()
        server.signInResult = .failure(failure("invalid_credentials", "Garmin said no."))
        let model = make(server)
        model.email = "runner@example.com"
        model.password = "wrong"
        await model.signIn()
        XCTAssertEqual(model.message, "Garmin said no.")
        XCTAssertTrue(model.messageIsError)
        XCTAssertEqual(model.password, "")
        XCTAssertEqual(model.email, "runner@example.com", "the email stays to retype only the password")
        XCTAssertEqual(model.step, .credentials)
        XCTAssertEqual(model.status, .disconnected)
        XCTAssertFalse(model.working)
    }

    func testAnUnreachableServerSaysSoPlainly() async {
        let server = FakeGarminServer()
        server.signInResult = .failure(APIError.network(URLError(.notConnectedToInternet)))
        let model = make(server)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        XCTAssertEqual(model.message, GarminConnectPresentation.unreachable)
        XCTAssertTrue(model.messageIsError)
    }

    func testACancelledSignInSaysNothing() async {
        let server = FakeGarminServer()
        server.signInResult = .failure(CancellationError())
        let model = make(server)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        XCTAssertNil(model.message)
    }

    func testMFAFlowAsksForTheCodeThenConnects() async {
        let server = FakeGarminServer()
        server.signInResult = .success(.needsCode)
        let model = make(server)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        XCTAssertEqual(model.step, .code)
        XCTAssertEqual(model.message, GarminConnectPresentation.codeSent)
        XCTAssertEqual(model.status, .disconnected)
        XCTAssertEqual(model.password, "")

        XCTAssertFalse(model.canSubmitCode)
        model.code = " 123 456 \n"
        XCTAssertTrue(model.canSubmitCode)
        await model.submitCode()
        XCTAssertEqual(server.codes, ["123 456"], "trimmed; the server strips inner spaces")
        XCTAssertEqual(model.code, "")
        XCTAssertEqual(model.step, .credentials)
        XCTAssertEqual(model.status, .connected)
        XCTAssertEqual(model.message, GarminConnectPresentation.connectedMessage)
        XCTAssertEqual(model.email, "")
    }

    func testAWrongCodeStaysOnTheCodeStepWithTheServersWords() async {
        let server = FakeGarminServer()
        server.signInResult = .success(.needsCode)
        server.codeResult = .failure(failure("mfa_invalid", "That code wasn’t right."))
        let model = make(server)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        model.code = "000000"
        await model.submitCode()
        XCTAssertEqual(model.step, .code)
        XCTAssertEqual(model.message, "That code wasn’t right.")
        XCTAssertTrue(model.messageIsError)
        XCTAssertEqual(model.code, "", "cleared to type the next one")
        XCTAssertEqual(model.status, .disconnected)
    }

    func testAnExpiredCodeGoesBackToEmailAndPassword() async {
        let server = FakeGarminServer()
        server.signInResult = .success(.needsCode)
        server.codeResult = .failure(failure("mfa_expired"))
        let model = make(server)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        model.code = "123456"
        await model.submitCode()
        XCTAssertEqual(model.step, .credentials)
        XCTAssertEqual(model.message, GarminConnectFailure.fallback["mfa_expired"])
        XCTAssertTrue(model.messageIsError)
    }

    func testStartOverLeavesTheCodeStep() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .disconnected, mfaPending: true)
        let model = make(server)
        await model.refresh()
        XCTAssertEqual(model.step, .code)
        model.code = "12"
        model.startOver()
        XCTAssertEqual(model.step, .credentials)
        XCTAssertEqual(model.code, "")
    }

    func testAReconnectAfterTheSavedSignInLapsedConnects() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .needsReconnect)
        let model = make(server)
        await model.refresh()
        XCTAssertEqual(model.status, .needsReconnect)
        XCTAssertEqual(model.step, .credentials)
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        XCTAssertEqual(model.status, .connected)
    }

    func testConnectedShowsUpcomingWorkoutsAndToleratesTheListFailing() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .connected)
        server.rows = [GarminScheduledWorkout(id: 1, date: "2026-12-09", name: "Easy 5k", deliveryState: "sent")]
        let model = make(server)
        await model.refresh()
        XCTAssertEqual(model.upcoming.map(\.name), ["Easy 5k"])
        server.upcomingError = URLError(.timedOut)
        await model.refresh()
        XCTAssertEqual(model.load, .loaded, "a failed list never fails the page")
        XCTAssertEqual(model.upcoming.map(\.name), ["Easy 5k"])
    }

    func testDisconnectForgetsTheConnectionAndTheList() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .connected)
        server.rows = [GarminScheduledWorkout(id: 1, date: "2026-12-09", name: "Easy 5k", deliveryState: "sent")]
        let model = make(server)
        await model.refresh()
        await model.disconnect()
        XCTAssertEqual(server.disconnects, 1)
        XCTAssertEqual(model.status, .disconnected)
        XCTAssertEqual(model.upcoming, [])
        XCTAssertEqual(model.step, .credentials)
        XCTAssertEqual(model.message, GarminConnectPresentation.disconnectedMessage)
    }

    func testAFailedDisconnectStaysConnectedAndSaysSo() async {
        let server = FakeGarminServer()
        server.current = GarminConnectState(status: .connected)
        server.disconnectError = URLError(.notConnectedToInternet)
        let model = make(server)
        await model.refresh()
        await model.disconnect()
        XCTAssertEqual(model.status, .connected)
        XCTAssertTrue(model.messageIsError)
    }

    func testChangesAreAnnounced() async {
        let server = FakeGarminServer()
        let model = make(server)
        var announced = 0
        model.onChange = { announced += 1 }
        model.email = "a@b.co"
        model.password = "pw"
        await model.signIn()
        XCTAssertEqual(announced, 1)
    }
}

// MARK: - Requests

/// Answers the Garmin Connect routes from a script and records each request.
private final class GarminConnectStub: URLProtocol {
    struct Seen { let method: String; let path: String; let body: String; let authorization: String? }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var seenLog: [Seen] = []
    nonisolated(unsafe) private static var replies: [String: (Int, String)] = [:]

    static func reset(_ replies: [String: (Int, String)]) {
        lock.withLock {
            seenLog = []
            self.replies = replies
        }
    }
    static var seen: [Seen] { lock.withLock { seenLog } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var bodyText = ""
        if let data = request.httpBody {
            bodyText = String(decoding: data, as: UTF8.self)
        } else if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            bodyText = String(decoding: data, as: UTF8.self)
        }
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        let (status, body): (Int, String) = Self.lock.withLock {
            Self.seenLog.append(Seen(method: method, path: path, body: bodyText,
                                     authorization: request.value(forHTTPHeaderField: "Authorization")))
            return Self.replies["\(method) \(path)"] ?? (404, #"{"error":"not_found"}"#)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class GarminConnectServiceTests: XCTestCase {
    private func service(_ replies: [String: (Int, String)]) -> GarminConnectService {
        GarminConnectStub.reset(replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GarminConnectStub.self]
        return GarminConnectService(
            api: APIClient(baseURL: URL(string: "https://example.invalid")!, session: URLSession(configuration: config)))
    }

    private let path = "/api/connectors/garmin-connect"

    func testReadsTheStatus() async throws {
        let service = service(["GET \(path)": (200, #"{"provider":"garmin_connect","status":"needs_reconnect","mfa_pending":false}"#)])
        let state = try await service.state()
        XCTAssertEqual(state, GarminConnectState(status: .needsReconnect))
        XCTAssertEqual(GarminConnectStub.seen.map { "\($0.method) \($0.path)" }, ["GET \(path)"])
    }

    func testSignInPostsEmailAndPasswordAndReadsConnected() async throws {
        let service = service(["POST \(path)": (200, #"{"provider":"garmin_connect","status":"connected","mfa_pending":false}"#)])
        let progress = try await service.signIn(email: "a@b.co", password: "pw")
        XCTAssertEqual(progress, .connected)
        let sent = try XCTUnwrap(GarminConnectStub.seen.first)
        XCTAssertEqual(sent.method, "POST")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? [String: String])
        XCTAssertEqual(json, ["email": "a@b.co", "password": "pw"])
    }

    func testSignInReadsNeedsMFA() async throws {
        let service = service(["POST \(path)": (200, #"{"provider":"garmin_connect","status":"needs_mfa","mfa_pending":true}"#)])
        let progress = try await service.signIn(email: "a@b.co", password: "pw")
        XCTAssertEqual(progress, .needsCode)
    }

    func testAnAnswerThatIsNeitherConnectedNorMFAIsNotAConnection() async {
        let service = service(["POST \(path)": (200, #"{"status":"disconnected"}"#)])
        do {
            _ = try await service.signIn(email: "a@b.co", password: "pw")
            XCTFail("expected a failure")
        } catch let error as GarminConnectFailure {
            XCTAssertEqual(error.code, "incomplete")
            XCTAssertFalse(error.text.isEmpty)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testSignInErrorsCarryTheServersMessage() async {
        let service = service(["POST \(path)": (400, #"{"error":"invalid_credentials","message":"Garmin didn’t accept that."}"#)])
        do {
            _ = try await service.signIn(email: "a@b.co", password: "pw")
            XCTFail("expected a failure")
        } catch let error as GarminConnectFailure {
            XCTAssertEqual(error.code, "invalid_credentials")
            XCTAssertEqual(error.text, "Garmin didn’t accept that.")
        } catch {
            XCTFail("\(error)")
        }
    }

    func testRateLimitKeepsItsRetryHint() async {
        let service = service(["POST \(path)": (429, #"{"error":"rate_limited","message":"Slow down.","retry_after_s":300}"#)])
        do {
            _ = try await service.signIn(email: "a@b.co", password: "pw")
            XCTFail("expected a failure")
        } catch let error as GarminConnectFailure {
            XCTAssertEqual(error.retryAfterSeconds, 300)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testTheCodeGoesToTheMFARouteAndItsErrorsAreRead() async throws {
        let ok = service(["POST \(path)/mfa": (200, #"{"provider":"garmin_connect","status":"connected","mfa_pending":false}"#)])
        let progress = try await ok.submit(code: "123456")
        XCTAssertEqual(progress, .connected)
        XCTAssertEqual(GarminConnectStub.seen.first?.body, #"{"code":"123456"}"#)

        for (status, code) in [(400, "mfa_invalid"), (410, "mfa_expired")] {
            let bad = service(["POST \(path)/mfa": (status, #"{"error":"\#(code)"}"#)])
            do {
                _ = try await bad.submit(code: "1")
                XCTFail("expected \(code)")
            } catch let error as GarminConnectFailure {
                XCTAssertEqual(error.code, code)
            }
        }
    }

    func testDisconnectSendsDelete() async throws {
        let service = service(["DELETE \(path)": (200, #"{"ok":true,"removed":true}"#)])
        try await service.disconnect()
        XCTAssertEqual(GarminConnectStub.seen.map { "\($0.method) \($0.path)" }, ["DELETE \(path)"])
        XCTAssertEqual(GarminConnectStub.seen.first?.body, "")
    }

    func testUpcomingReadsTheScheduledWorkouts() async throws {
        let service = service(["GET /api/scheduled-workouts": (200, #"{"from":"2026-12-07","to":"2027-01-04","rows":[{"id":5,"date":"2026-12-09","name":"Easy 5k","delivery_state":"scheduled","sent_to_device":false}]}"#)])
        let rows = try await service.upcoming()
        XCTAssertEqual(rows, [GarminScheduledWorkout(id: 5, date: "2026-12-09", name: "Easy 5k", deliveryState: "scheduled")])
    }
}
