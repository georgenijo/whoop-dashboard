import XCTest
@testable import Coach

/// Intercepts every request made through a session built from `session()`.
private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.append(request)
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class BridgeLabTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var originalToken: String?
    private var originalKey: String?
    private var unauthorizedPosts = 0
    private var observer: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        suite = "BridgeLabTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        originalToken = KeychainStore.loadSessionToken()
        originalKey = KeychainStore.loadBridgeKey()
        StubURLProtocol.handler = nil
        StubURLProtocol.seen = []
        unauthorizedPosts = 0
        observer = NotificationCenter.default.addObserver(
            forName: .apiUnauthorized, object: nil, queue: nil
        ) { [weak self] _ in self?.unauthorizedPosts += 1 }
    }

    override func tearDown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        defaults.removePersistentDomain(forName: suite)
        if let originalToken { KeychainStore.saveSessionToken(originalToken) } else { KeychainStore.deleteSessionToken() }
        if let originalKey { KeychainStore.saveBridgeKey(originalKey) } else { KeychainStore.deleteBridgeKey() }
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func bridgeClient(key: String? = "pair-key") -> APIClient {
        APIClient(
            baseURLProvider: { BridgeSettings.url(defaults: self.defaults) },
            bridgeKey: { key },
            session: StubURLProtocol.session()
        )
    }

    // MARK: Build configuration

    func testLabBuildDefaultsToLabServer() {
        #if COACH_LAB
        XCTAssertEqual(
            APIClient.productionBaseURL.absoluteString,
            "https://georges-mac-mini-1.tail1fdfb0.ts.net:8790"
        )
        #else
        XCTFail("Tests must build with COACH_LAB")
        #endif
    }

    // MARK: URL + key storage

    func testBridgeURLDefaultsAndPersists() {
        XCTAssertEqual(BridgeSettings.url(defaults: defaults), BridgeSettings.defaultURL)
        XCTAssertEqual(BridgeSettings.defaultURL.absoluteString,
                       "https://georges-mac-mini-1.tail1fdfb0.ts.net:8791")

        XCTAssertTrue(BridgeSettings.saveURL("  http://192.168.1.5:8791  ", defaults: defaults))
        XCTAssertEqual(BridgeSettings.url(defaults: defaults).absoluteString, "http://192.168.1.5:8791")

        XCTAssertTrue(BridgeSettings.saveURL("", defaults: defaults), "empty resets to default")
        XCTAssertEqual(BridgeSettings.url(defaults: defaults), BridgeSettings.defaultURL)
    }

    func testBridgeURLRejectsGarbageAndKeepsPreviousValue() {
        XCTAssertTrue(BridgeSettings.saveURL("https://bridge.example:1234", defaults: defaults))
        for bad in ["not a url", "ftp://host", "https://", "just-a-host"] {
            XCTAssertFalse(BridgeSettings.saveURL(bad, defaults: defaults), bad)
        }
        XCTAssertEqual(BridgeSettings.url(defaults: defaults).absoluteString, "https://bridge.example:1234")
    }

    func testPairingKeyRoundTripsThroughKeychainAndTrims() {
        KeychainStore.deleteBridgeKey()
        XCTAssertNil(BridgeSettings.pairingKey())

        XCTAssertTrue(BridgeSettings.savePairingKey("  abc123\n"))
        XCTAssertEqual(KeychainStore.loadBridgeKey(), "abc123")
        XCTAssertEqual(BridgeSettings.pairingKey(), "abc123")

        XCTAssertTrue(BridgeSettings.savePairingKey("   "), "blank clears the key")
        XCTAssertNil(BridgeSettings.pairingKey())
    }

    func testBridgeKeyIsIndependentOfSessionToken() {
        KeychainStore.saveSessionToken("session")
        KeychainStore.saveBridgeKey("pair")
        KeychainStore.deleteSessionToken()
        XCTAssertEqual(KeychainStore.loadBridgeKey(), "pair")
        KeychainStore.deleteBridgeKey()
        KeychainStore.saveSessionToken("session")
        XCTAssertEqual(KeychainStore.loadSessionToken(), "session")
    }

    // MARK: Request headers

    func testBridgeRequestsCarryPairingKeyAndBearer() {
        KeychainStore.saveSessionToken("tok-123")
        let request = bridgeClient().makeRequest(path: "/api/threads", query: nil, method: "GET", bodyData: nil)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Bridge-Key"), "pair-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
        XCTAssertEqual(request.url?.host, "georges-mac-mini-1.tail1fdfb0.ts.net")
        XCTAssertEqual(request.url?.port, 8791)
    }

    func testRegularClientNeverSendsBridgeKey() {
        KeychainStore.saveBridgeKey("pair-key")
        KeychainStore.saveSessionToken("tok-123")
        let plain = APIClient(baseURL: URL(string: "https://lab.example")!, session: StubURLProtocol.session())
        let request = plain.makeRequest(path: "/api/x", query: nil, method: "GET", bodyData: nil)
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Bridge-Key"))
    }

    func testBridgeBaseURLFollowsSettingsWithoutRebuildingClient() {
        let client = bridgeClient()
        XCTAssertTrue(BridgeSettings.saveURL("https://other.example:9", defaults: defaults))
        let request = client.makeRequest(path: "/status", query: nil, method: "GET", bodyData: nil)
        XCTAssertEqual(request.url?.absoluteString, "https://other.example:9/status")
    }

    func testChatServiceTalksToBridgeWithHeaders() async throws {
        KeychainStore.saveSessionToken("tok-123")
        StubURLProtocol.handler = { _ in (200, Data("[]".utf8)) }
        let threads = try await ChatService(api: bridgeClient()).listThreads()
        XCTAssertTrue(threads.isEmpty)
        let seen = try XCTUnwrap(StubURLProtocol.seen.last)
        XCTAssertEqual(seen.url?.path, "/api/threads")
        XCTAssertEqual(seen.url?.port, 8791)
        XCTAssertEqual(seen.value(forHTTPHeaderField: "X-Bridge-Key"), "pair-key")
        XCTAssertEqual(seen.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
    }

    // MARK: 403 handling

    func testBridge403SurfacesKeyErrorAndDoesNotSignOut() async throws {
        KeychainStore.saveSessionToken("tok-123")
        StubURLProtocol.handler = { _ in (403, Data(#"{"error":"bad key"}"#.utf8)) }

        do {
            _ = try await ChatService(api: bridgeClient()).listThreads()
            XCTFail("expected bridgeKeyRejected")
        } catch APIError.bridgeKeyRejected {
            // expected
        }
        XCTAssertEqual(KeychainStore.loadSessionToken(), "tok-123", "session token must survive a 403")
        // handleUnauthorized posts on the main actor; give it a turn if it were to fire.
        await Task.yield()
        XCTAssertEqual(unauthorizedPosts, 0)
    }

    func testBridge403OnStreamingSendDoesNotSignOut() async throws {
        KeychainStore.saveSessionToken("tok-123")
        StubURLProtocol.handler = { _ in (403, Data()) }
        var thrown: Error?
        do {
            for try await _ in ChatService(api: bridgeClient()).send(threadId: nil, content: "hi") {}
        } catch {
            thrown = error
        }
        guard case APIError.bridgeKeyRejected? = thrown else {
            return XCTFail("expected bridgeKeyRejected, got \(String(describing: thrown))")
        }
        XCTAssertEqual(KeychainStore.loadSessionToken(), "tok-123")
        XCTAssertEqual(unauthorizedPosts, 0)
    }

    func testRegular403IsStillAServerError() async {
        StubURLProtocol.handler = { _ in (403, Data()) }
        let plain = APIClient(baseURL: URL(string: "https://lab.example")!, session: StubURLProtocol.session())
        do {
            let _: APIEmptyResponse = try await plain.get("/api/x")
            XCTFail("expected serverError")
        } catch APIError.serverError(let code) {
            XCTAssertEqual(code, 403)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testBridge401IsAnExpiredSession() async {
        KeychainStore.saveSessionToken("expired")
        StubURLProtocol.handler = { _ in (401, Data()) }
        do {
            _ = try await ChatService(api: bridgeClient()).listThreads()
            XCTFail("expected unauthorized")
        } catch APIError.unauthorized {
            // expected: only an invalid session token signs the user out
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // MARK: Status mapping

    private func status(ok: Bool = true, loggedIn: Bool, auth: String? = nil, sub: String? = nil) -> BridgeStatus {
        BridgeStatus(ok: ok, bridgeVersion: "1.0.0",
                     claude: .init(loggedIn: loggedIn, authMethod: auth, subscriptionType: sub))
    }

    func testStatusMessages() {
        XCTAssertEqual(
            BridgeConnection.outcome(for: .success(status(loggedIn: true, auth: "claude.ai", sub: "max"))),
            .init(message: "Connected · Claude signed in (max)", isConnected: true)
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .success(status(loggedIn: true, auth: "claude.ai"))).message,
            "Connected · Claude signed in (claude.ai)"
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .success(status(loggedIn: true))).message,
            "Connected · Claude signed in"
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .success(status(loggedIn: false))),
            .init(message: "Claude isn't signed in on that computer", isConnected: false)
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .failure(APIError.bridgeKeyRejected)),
            .init(message: "Bridge pairing key is wrong", isConnected: false)
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .failure(APIError.network(URLError(.cannotConnectToHost)))).message,
            "Can't reach the bridge"
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .failure(APIError.serverError(502))).message,
            "Can't reach the bridge"
        )
        XCTAssertEqual(
            BridgeConnection.outcome(for: .failure(APIError.unauthorized)).message,
            "Session expired. Sign in again."
        )
    }

    func testCheckConnectionDecodesStatusEndpoint() async throws {
        KeychainStore.saveSessionToken("tok-123")
        let json = #"{"ok":true,"bridgeVersion":"0.1.0","claude":{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"max"}}"#
        StubURLProtocol.handler = { _ in (200, Data(json.utf8)) }
        let outcome = await BridgeConnection.check(client: bridgeClient())
        XCTAssertEqual(outcome.message, "Connected · Claude signed in (max)")
        XCTAssertTrue(outcome.isConnected)
        let seen = try XCTUnwrap(StubURLProtocol.seen.last)
        XCTAssertEqual(seen.url?.path, "/status")
        XCTAssertEqual(seen.value(forHTTPHeaderField: "X-Bridge-Key"), "pair-key")

        StubURLProtocol.handler = { _ in (403, Data()) }
        let denied = await BridgeConnection.check(client: bridgeClient())
        XCTAssertEqual(denied.message, "Bridge pairing key is wrong")
        XCTAssertFalse(denied.isConnected)
    }
}
