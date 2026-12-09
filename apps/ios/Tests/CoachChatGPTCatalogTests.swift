import XCTest
@testable import Coach

/// ChatGPT catalog freshness and connection state on the shared store.
@MainActor
final class CoachChatGPTCatalogTests: XCTestCase {
    private var session: URLSession!
    private var api: APIClient!

    override func setUp() async throws {
        CatalogStubProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogStubProtocol.self]
        session = URLSession(configuration: configuration)
        api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)
    }

    override func tearDown() async throws {
        CatalogStubProtocol.release()
        session.invalidateAndCancel()
    }

    func testOpeningThePickerReusesTheFreshChatGPTCatalog() async {
        let store = CoachModelStore()
        await store.load(api: api)
        await store.load(api: api, maxAge: 30)
        await store.load(api: api, maxAge: 30)

        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 1)
    }

    func testReconnectSurvivesPreferenceSaveAndCatalogTransportFailure() async {
        let store = CoachModelStore()
        await store.load(api: api)
        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        XCTAssertNotNil(store.chatGPTCheckedAt)

        store.markChatGPTReconnect(account: store.account)
        let cursor = CoachModelOption(id: "cursor:test", label: "Test", detail: nil, provider: .cursor)
        await store.selectModel(cursor, api: api)
        XCTAssertEqual(store.confirmed?.modelPref, cursor.id)
        XCTAssertEqual(store.selection.health(.chatGPT), .reauthorizationRequired)
        XCTAssertNil(store.chatGPTCheckedAt)

        CatalogStubProtocol.failChatGPTCatalog()
        await store.load(api: api, maxAge: 30)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 2)
        XCTAssertEqual(store.selection.health(.chatGPT), .reauthorizationRequired)
        XCTAssertNotNil(store.catalogsCheckedAt)
        XCTAssertNil(store.chatGPTCheckedAt)
        await store.load(api: api, maxAge: 30)
        XCTAssertEqual(CatalogStubProtocol.chatGPTRequests, 3)
    }

    func testReconnectCallbackFromAnOldAccountCannotChangeCurrentHealth() async {
        let store = CoachModelStore()
        await store.load(api: api)
        let old = store.account
        store.reset()
        await store.load(api: api)
        let confirmedAt = store.chatGPTCheckedAt

        store.markChatGPTReconnect(account: old)

        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        XCTAssertEqual(store.chatGPTCheckedAt, confirmedAt)
    }

    func testClosingPickerDuringInitialLoadStillHydratesTheStore() async throws {
        let store = CoachModelStore()
        CatalogStubProtocol.hold()
        let initial = Task { await store.load(api: api) }
        let deadline = ContinuousClock.now + .seconds(2)
        while CatalogStubProtocol.settingsRequests == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
        let started = expectation(description: "Presentation entered the shared refresh")
        let presentation = Task {
            started.fulfill()
            await store.load(api: api, maxAge: 30)
        }
        await fulfillment(of: [started], timeout: 1)
        presentation.cancel()
        CatalogStubProtocol.release()
        await initial.value
        await presentation.value
        XCTAssertEqual(store.confirmedOption?.id, "anthropic:claude-sonnet-5-5")
        XCTAssertEqual(CatalogStubProtocol.settingsRequests, 1)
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
        if path == "/api/settings", request.httpMethod == "GET" {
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
        case "/api/settings" where request.httpMethod == "POST":
            body = #"{"model_pref":"cursor:test","coach_effort":"high","cursor_available":true}"#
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
