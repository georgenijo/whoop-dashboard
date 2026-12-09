import XCTest
@testable import Coach

/// The model picker's shared loading: every conversation makes a picker, and
/// the catalogs behind it are slow, so pickers share one request.
@MainActor
final class CoachModelSelectionCacheTests: XCTestCase {
    private var session: URLSession!
    private var api: APIClient!

    override func setUp() async throws {
        CatalogStubProtocol.reset()
        CoachModelSelectionCache.clearSession()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogStubProtocol.self]
        session = URLSession(configuration: configuration)
        api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)
    }

    override func tearDown() async throws {
        CoachModelSelectionCache.clearSession()
        session.invalidateAndCancel()
    }

    func testOverlappingRefreshesShareOneRequest() async throws {
        async let first = CoachModelSelectionCache.refresh(api: api)
        async let second = CoachModelSelectionCache.refresh(api: api)
        let results = try await [first, second]

        XCTAssertEqual(results.compactMap { $0?.modelPref }, ["anthropic:claude-sonnet-5-5", "anthropic:claude-sonnet-5-5"])
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
    }

    func testARecentSelectionIsReusedWithoutARequest() async throws {
        _ = try await CoachModelSelectionCache.refresh(api: api)
        let reused = try await CoachModelSelectionCache.refresh(api: api, ifOlderThan: 60)

        XCTAssertNotNil(reused)
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
    }

    func testForceAlwaysAsksTheServer() async throws {
        _ = try await CoachModelSelectionCache.refresh(api: api)
        _ = try await CoachModelSelectionCache.refresh(api: api, ifOlderThan: 60, force: true)

        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 2)
    }

    func testOpeningThePickerReusesTheFreshChatGPTCatalog() async {
        let store = CoachModelStore(cache: nil)
        await store.load(api: api)
        await store.refreshForPresentation(api: api)
        await store.refreshForPresentation(api: api)

        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 1)
    }

    func testReconnectStatusSurvivesSettingsSaveAndCatalogTransportFailure() async {
        let store = CoachModelStore(cache: nil)
        await store.load(api: api)
        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        let earlier = store.selection

        store.markChatGPTReconnect()
        XCTAssertEqual(store.selection.health(.chatGPT), .reauthorizationRequired)
        XCTAssertNil(CoachModelSelectionCache.loadedAt)
        let session = CoachModelSelectionCache.beginSave()
        CoachModelSelectionCache.endSave(session: session, selection: earlier)
        XCTAssertNil(CoachModelSelectionCache.loadedAt)
        XCTAssertEqual(CoachModelSelectionCache.latest?.health(.chatGPT), .reauthorizationRequired)

        CatalogStubProtocol.failChatGPTCatalog()
        await store.refreshForPresentation(api: api)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 2)
        XCTAssertEqual(store.selection.health(.chatGPT), .reauthorizationRequired)
        XCTAssertNil(CoachModelSelectionCache.loadedAt)
        await store.refreshForPresentation(api: api)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 3)
    }

    func testReconnectFromAnOldPresenterCannotChangeTheNextAccount() async {
        let old = CoachModelStore(cache: nil)
        await old.load(api: api)
        CoachModelSelectionCache.clearSession()
        let current = CoachModelStore(cache: nil)
        await current.load(api: api)
        let confirmedAt = CoachModelSelectionCache.loadedAt

        old.markChatGPTReconnect()

        XCTAssertEqual(CoachModelSelectionCache.latest?.health(.chatGPT), .ready)
        XCTAssertEqual(CoachModelSelectionCache.loadedAt, confirmedAt)
        XCTAssertNil(old.confirmedOption)
    }

    func testClosingPickerDuringInitialLoadStillHydratesThePresenter() async throws {
        let store = CoachModelStore(cache: nil)
        CatalogStubProtocol.hold()
        let initial = Task { await store.load(api: api) }
        while CatalogStubProtocol.settingsRequests == 0 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let started = expectation(description: "Presentation entered the shared refresh")
        let presentation = Task {
            started.fulfill()
            await store.refreshForPresentation(api: api)
        }
        await fulfillment(of: [started], timeout: 1)
        presentation.cancel()
        CatalogStubProtocol.release()
        await initial.value
        await presentation.value
        XCTAssertEqual(store.confirmedOption?.id, "anthropic:claude-sonnet-5-5")
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
    }

    /// Starts a refresh and returns once the server has received it, with
    /// the response held back until `release` is called.
    private func refreshInFlight() async throws -> (Task<CoachModelSelection?, Error>, () -> Void) {
        CatalogStubProtocol.hold()
        let request = Task { try await CoachModelSelectionCache.refresh(api: api) }
        while CatalogStubProtocol.settingsRequests == 0 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return (request, CatalogStubProtocol.release)
    }

    func testASaveDuringTheRequestDiscardsItsResult() async throws {
        let (request, release) = try await refreshInFlight()
        let session = CoachModelSelectionCache.beginSave()
        release()
        let result = try await request.value
        CoachModelSelectionCache.endSave(session: session, selection: nil)

        XCTAssertNil(result)
        XCTAssertNil(CoachModelSelectionCache.latest)
    }

    func testSignOutDiscardsARequestStillRunning() async throws {
        let (request, release) = try await refreshInFlight()
        CoachModelSelectionCache.clearSession()
        release()

        let result = try await request.value
        XCTAssertNil(result)
        XCTAssertNil(CoachModelSelectionCache.latest)
    }
}

private final class CatalogStubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _settingsRequests = 0
    private static var _chatGPTRequests = 0
    private static var _failChatGPT = false

    static var settingsRequests: Int {
        lock.lock(); defer { lock.unlock() }
        return _settingsRequests
    }

    static var chatGPTRequests: Int {
        lock.lock(); defer { lock.unlock() }
        return _chatGPTRequests
    }

    private static var gate: DispatchSemaphore?

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        _settingsRequests = 0
        _chatGPTRequests = 0
        _failChatGPT = false
        gate = nil
    }

    static func failChatGPTCatalog() {
        lock.lock(); defer { lock.unlock() }
        _failChatGPT = true
    }

    /// Hold the settings response until `release`.
    static func hold() {
        lock.lock(); defer { lock.unlock() }
        gate = DispatchSemaphore(value: 0)
    }

    static func release() {
        lock.lock(); let held = gate; gate = nil; lock.unlock()
        held?.signal()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let path = request.url?.path else { return }
        if path == "/api/me/chatgpt-models" {
            Self.lock.lock()
            Self._chatGPTRequests += 1
            let failure = Self._failChatGPT
            Self.lock.unlock()
            if failure {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
        }
        if path == "/api/settings" {
            Self.lock.lock(); Self._settingsRequests += 1; let held = Self.gate; Self.lock.unlock()
            if let held {
                // Answer from another thread once released; never block the
                // loading thread itself.
                DispatchQueue.global().async { [self] in
                    held.wait()
                    respond(path: path)
                }
                return
            }
        }
        respond(path: path)
    }

    private func respond(path: String) {
        let body: String
        switch path {
        case "/api/settings":
            body = """
            {"model_pref":"anthropic:claude-sonnet-5-5","coach_effort":"high","cursor_available":true}
            """
        case "/api/me/cursor-models", "/api/me/anthropic-models", "/api/me/chatgpt-models":
            body = #"{"status":"ready","models":[]}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
