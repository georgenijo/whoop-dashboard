import XCTest
@testable import Coach

/// The app's one `CoachModelStore`: saves queue in order and fall back to the
/// server's state, health is fetched apart from the preference, an older
/// answer never overwrites a newer one, and presenters share one request.
///
/// Every race is staged with `ModelServer.hold`, which keeps a request's
/// answer (computed when it arrived) until `release`.
@MainActor
final class CoachModelStoreTests: XCTestCase {
    private var session: URLSession!
    private var api: APIClient!

    private let claude = "anthropic:claude-sonnet-5-5"
    private let cursor = "cursor:composer-2.5"

    override func setUp() async throws {
        ModelServer.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelServer.self]
        session = URLSession(configuration: configuration)
        api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)
    }

    override func tearDown() async throws {
        ModelServer.releaseAll()
        session.invalidateAndCancel()
    }

    /// A store that loaded the stub server's state.
    private func loadedStore() async -> CoachModelStore {
        let store = CoachModelStore()
        await store.load(api: api)
        XCTAssertTrue(store.hasLoadedSettings)
        return store
    }

    private func option(_ id: String, in store: CoachModelStore) throws -> CoachModelOption {
        try XCTUnwrap(store.selection.options.first { $0.id == id })
    }

    private func waitForRequests(_ key: String, count: Int) async throws {
        for _ in 0..<400 where ModelServer.count(key) < count {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertGreaterThanOrEqual(ModelServer.count(key), count, "\(key) never arrived")
    }

    private func assertMatchesServer(_ store: CoachModelStore, file: StaticString = #filePath, line: UInt = #line) {
        let server = ModelServer.state
        XCTAssertEqual(store.selection.modelPref, server.modelPref, file: file, line: line)
        XCTAssertEqual(store.selection.effort, server.effort, file: file, line: line)
        XCTAssertFalse(store.isSaving, file: file, line: line)
    }

    // MARK: Saves

    func testASwitchOverlappingAFailingSaveEndsOnTheServersState() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        // Settings changes reasoning; its save will fail, and is slow.
        ModelServer.failNextPost()
        ModelServer.hold("POST /api/settings")
        async let reasoning: Void = store.selectEffort(.medium, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        // Meanwhile the chat switches to Cursor; that save succeeds.
        async let switchModel: Void = store.selectModel(cursorOption, api: api)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(store.selection.modelPref, cursor, "the choice shows at once")
        XCTAssertEqual(ModelServer.count("POST /api/settings"), 1, "the second save waits its turn")
        ModelServer.releaseAll()
        _ = await (reasoning, switchModel)

        XCTAssertEqual(ModelServer.state.modelPref, cursor)
        XCTAssertEqual(ModelServer.state.effort, .high)
        assertMatchesServer(store)
        XCTAssertEqual(store.errorMessage, "Couldn’t change reasoning. Please try again.")
    }

    func testADelayedOlderAnswerNeverOverwritesANewerSave() async throws {
        let store = await loadedStore()
        ModelServer.hold("POST /api/settings")
        async let older: Void = store.selectEffort(.low, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        async let newer: Void = store.selectEffort(.medium, api: api)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(store.selection.effort, .medium)
        ModelServer.releaseAll()
        _ = await (older, newer)

        XCTAssertEqual(ModelServer.postedEfforts, ["low", "medium"], "saved in the order they were made")
        XCTAssertEqual(ModelServer.state.effort, .medium)
        assertMatchesServer(store)
    }

    func testASaveSendsOnlyItsOwnChange() async throws {
        let store = await loadedStore()
        await store.selectEffort(.low, api: api)
        XCTAssertEqual(ModelServer.lastPostKeys, ["coach_effort"])
    }

    func testAFailedSaveFallsBackToTheServersState() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        ModelServer.failNextPost()
        await store.selectModel(cursorOption, api: api)
        XCTAssertEqual(store.selection.modelPref, claude)
        assertMatchesServer(store)
    }

    // MARK: Sending waits for the shown model

    /// What ChatView's send does: wait on the gate, then post /api/chat.
    private func sendLikeTheChat(_ store: CoachModelStore) async -> Bool {
        guard await ChatSendGate.modelReady(store) else { return false }
        do {
            for try await _ in ChatService(api: api).send(threadId: nil, content: "How was my week?", images: []) {}
        } catch {}
        return true
    }

    func testASendRightAfterAModelChangeGoesOnTheNewModel() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        // A reasoning save is slow; the switch to Cursor queues behind it,
        // and the sheet is swiped away while both are saving.
        ModelServer.hold("POST /api/settings")
        async let reasoning: Void = store.selectEffort(.medium, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        async let switchModel: Void = store.selectModel(cursorOption, api: api)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(store.selection.modelPref, cursor, "the mark already shows Cursor")

        async let sent = sendLikeTheChat(store)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0, "the message waits for the saves")
        ModelServer.releaseAll()
        let didSend = await sent
        _ = await (reasoning, switchModel)

        XCTAssertTrue(didSend)
        XCTAssertEqual(ModelServer.requestLog.filter { $0.hasPrefix("POST") },
                       ["POST /api/settings", "POST /api/settings", "POST /api/chat"])
        XCTAssertEqual(ModelServer.chatSentWithModels, [cursor], "the reply ran on the model shown")
    }

    func testAFailedModelSaveKeepsTheMessageUnsent() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        ModelServer.failNextPost()
        ModelServer.hold("POST /api/settings")
        async let switchModel: Void = store.selectModel(cursorOption, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        async let sent = sendLikeTheChat(store)
        try await Task.sleep(for: .milliseconds(30))
        ModelServer.releaseAll()
        let didSend = await sent
        _ = await switchModel

        XCTAssertFalse(didSend, "not sent on the old model")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0)
        XCTAssertEqual(store.selection.modelPref, claude, "the mark is back on the saved model")
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(ChatSendGate.modelNotSaved.contains("wasn’t sent"))
    }

    func testASendWithNothingSavingGoesAtOnce() async throws {
        let store = await loadedStore()
        let didSend = await sendLikeTheChat(store)
        XCTAssertTrue(didSend)
        XCTAssertEqual(ModelServer.count("POST /api/settings"), 0)
        XCTAssertEqual(ModelServer.chatSentWithModels, [claude])
    }

    // MARK: Preference and health are separate

    func testASaveNeitherClearsOutOfUsageNorRenewsCatalogFreshness() async throws {
        let store = await loadedStore()
        // A refresh finds the Cursor plan out of usage.
        ModelServer.state.cursorFailure = "quota"
        await store.load(api: api, force: true)
        XCTAssertEqual(store.selection.health(.cursor), .outOfUsage)
        let checked = try XCTUnwrap(store.catalogsCheckedAt)

        await store.selectEffort(.low, api: api)

        XCTAssertEqual(store.selection.effort, .low)
        XCTAssertEqual(store.selection.health(.cursor), .outOfUsage, "a save must not clear the warning")
        XCTAssertEqual(store.catalogsCheckedAt, checked, "a save is not a provider check")
        // So opening the sheet within its reuse window still shows the warning,
        // and once the window passes it asks the providers again.
        let fetches = ModelServer.count("GET /api/me/cursor-models")
        await store.load(api: api, maxAge: 30)
        XCTAssertEqual(ModelServer.count("GET /api/me/cursor-models"), fetches)
        await store.load(api: api, maxAge: 0)
        XCTAssertEqual(ModelServer.count("GET /api/me/cursor-models"), fetches + 1)
    }

    // MARK: Refreshes

    func testAReplyEndingDuringARefreshFetchesOnceMoreAndSeesTheFailure() async throws {
        let store = await loadedStore()
        let before = ModelServer.count("GET /api/settings")
        // A quiet refresh reads healthy catalogs, and its answer is held.
        ModelServer.hold("GET /api/me/cursor-models")
        async let refresh: Void = store.load(api: api)
        try await waitForRequests("GET /api/me/cursor-models", count: 2)
        // The reply then fails on quota and ends (twice, as two lines might).
        ModelServer.state.cursorFailure = "quota"
        async let ended: Void = store.turnEnded(api: api)
        async let endedAgain: Void = store.turnEnded(api: api)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(store.isLoading, "the follow-up is quiet")
        ModelServer.releaseAll()
        _ = await (refresh, ended, endedAgain)

        XCTAssertEqual(ModelServer.count("GET /api/settings"), before + 2, "one follow-up fetch, not more")
        XCTAssertEqual(store.selection.cursorFailure?.reason, .quota)
        XCTAssertEqual(store.selection.health(.cursor), .outOfUsage)
    }

    func testARefreshThatRacedASaveKeepsTheSavedChoice() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        // The refresh reads the old model, then its answer is held.
        ModelServer.hold("GET /api/settings")
        async let refresh: Void = store.load(api: api, maxAge: 0)
        try await waitForRequests("GET /api/settings", count: 2)
        await store.selectModel(cursorOption, api: api)
        ModelServer.releaseAll()
        _ = await refresh
        XCTAssertEqual(store.selection.modelPref, cursor)
        assertMatchesServer(store)
    }

    func testARecheckStartedDuringASlowerRefreshWins() async throws {
        let store = await loadedStore()
        ModelServer.hold("GET /api/me/cursor-models")
        async let older: Void = store.load(api: api)
        try await waitForRequests("GET /api/me/cursor-models", count: 2)
        ModelServer.state.cursorFailure = "quota"
        await store.load(api: api, force: true)
        XCTAssertEqual(store.selection.health(.cursor), .outOfUsage)
        ModelServer.releaseAll()
        _ = await older
        XCTAssertEqual(store.selection.health(.cursor), .outOfUsage, "the older healthy answer is dropped")
        XCTAssertFalse(store.isLoading)
    }

    func testOverlappingLoadsShareOneRequest() async throws {
        let store = CoachModelStore()
        async let first: Void = store.load(api: api)
        async let second: Void = store.load(api: api)
        _ = await (first, second)
        XCTAssertEqual(ModelServer.count("GET /api/settings"), 1)
    }

    func testRecentCatalogsAreReusedAndForceAsksAgain() async throws {
        let store = await loadedStore()
        await store.load(api: api, maxAge: 60)
        XCTAssertEqual(ModelServer.count("GET /api/settings"), 1)
        await store.load(api: api, maxAge: 60, force: true)
        XCTAssertEqual(ModelServer.count("GET /api/settings"), 2)
    }

    func testAnOldAccountsSlowRecheckDoesNotBlockTheNextAccount() async throws {
        let store = await loadedStore()
        // Account A starts a slow forced re-check.
        ModelServer.hold("GET /api/settings")
        async let oldRecheck: Void = store.load(api: api, force: true)
        try await waitForRequests("GET /api/settings", count: 2)
        XCTAssertTrue(store.isLoading)
        // Sign out; account B signs in and its load finishes.
        store.reset()
        await store.load(api: api)
        XCTAssertFalse(store.isLoading, "B's picker isn't blocked by A's request")
        XCTAssertTrue(store.canChoose)
        let fetches = ModelServer.count("GET /api/settings")
        ModelServer.releaseAll()
        _ = await oldRecheck
        XCTAssertFalse(store.isLoading, "A's request ending doesn't change B's count")
        XCTAssertTrue(store.canChoose)
        XCTAssertEqual(ModelServer.count("GET /api/settings"), fetches, "A's waiter starts no follow-up")
    }

    func testSignOutDropsARequestStillRunning() async throws {
        let store = CoachModelStore()
        ModelServer.hold("GET /api/settings")
        async let load: Void = store.load(api: api)
        try await waitForRequests("GET /api/settings", count: 1)
        store.reset()
        ModelServer.releaseAll()
        _ = await load
        XCTAssertFalse(store.hasLoadedSettings)
        XCTAssertNil(store.catalogsCheckedAt)
    }

    func testAReplyEndingIsWhenTheModelLineRefreshes() {
        XCTAssertTrue(CoachModelPicker.turnEnded(wasSending: true, isSending: false))
        XCTAssertFalse(CoachModelPicker.turnEnded(wasSending: false, isSending: true))
        XCTAssertFalse(CoachModelPicker.turnEnded(wasSending: false, isSending: false))
    }
}

/// A Coach server with real settings state. Each answer is computed when the
/// request arrives; `hold` keeps the next matching one ("GET /api/settings")
/// until `releaseAll`, which is how a test stages a slow response.
private final class ModelServer: URLProtocol {
    struct State {
        var modelPref = "anthropic:claude-sonnet-5-5"
        var effort = CoachEffort.high
        /// `recent_failure.reason` on the Cursor catalog, if any.
        var cursorFailure: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _state = State()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    nonisolated(unsafe) private static var holds: Set<String> = []
    nonisolated(unsafe) private static var held: [DispatchSemaphore] = []
    nonisolated(unsafe) private static var failPosts = 0
    nonisolated(unsafe) private static var _postedEfforts: [String] = []
    nonisolated(unsafe) private static var _lastPostKeys: [String] = []
    nonisolated(unsafe) private static var _requestLog: [String] = []
    nonisolated(unsafe) private static var _chatSentWithModels: [String] = []

    static var state: State {
        get { lock.withLock { _state } }
        set { lock.withLock { _state = newValue } }
    }
    static var postedEfforts: [String] { lock.withLock { _postedEfforts } }
    static var lastPostKeys: [String] { lock.withLock { _lastPostKeys } }
    /// Every request, in the order it arrived.
    static var requestLog: [String] { lock.withLock { _requestLog } }
    /// The saved model when each /api/chat arrived: what the reply runs on.
    static var chatSentWithModels: [String] { lock.withLock { _chatSentWithModels } }
    static func count(_ key: String) -> Int { lock.withLock { counts[key, default: 0] } }
    static func hold(_ key: String) { lock.withLock { _ = holds.insert(key) } }
    static func failNextPost() { lock.withLock { failPosts += 1 } }

    static func reset() {
        releaseAll()
        lock.withLock {
            _state = State()
            counts = [:]
            holds = []
            failPosts = 0
            _postedEfforts = []
            _lastPostKeys = []
            _requestLog = []
            _chatSentWithModels = []
        }
    }

    static func releaseAll() {
        let gates = lock.withLock { () -> [DispatchSemaphore] in
            defer { held = [] }
            return held
        }
        gates.forEach { $0.signal() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
        let sent = Self.bodyData(of: request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let (status, body, gate) = Self.lock.withLock { () -> (Int, String, DispatchSemaphore?) in
            Self.counts[key, default: 0] += 1
            Self._requestLog.append(key)
            var gate: DispatchSemaphore?
            if Self.holds.remove(key) != nil {
                gate = DispatchSemaphore(value: 0)
                Self.held.append(gate!)
            }
            switch key {
            case "POST /api/settings":
                Self._lastPostKeys = (sent ?? [:]).keys.sorted()
                if let effort = sent?["coach_effort"] as? String { Self._postedEfforts.append(effort) }
                if Self.failPosts > 0 {
                    Self.failPosts -= 1
                    return (500, "{}", gate)
                }
                if let model = sent?["model_pref"] as? String { Self._state.modelPref = model }
                if let effort = (sent?["coach_effort"] as? String).flatMap(CoachEffort.init(rawValue:)) {
                    Self._state.effort = effort
                }
                return (200, Self.settingsBody(Self._state), gate)
            case "GET /api/settings":
                return (200, Self.settingsBody(Self._state), gate)
            case "POST /api/chat":
                Self._chatSentWithModels.append(Self._state.modelPref)
                return (200, "", gate)
            case "GET /api/me/cursor-models":
                let failure = Self._state.cursorFailure.map { #","recent_failure":{"reason":"\#($0)","at":"2026-12-09T12:00:00Z"}"# } ?? ""
                return (200, #"{"status":"ready","models":[{"id":"composer-2.5","display_name":"Composer 2.5","description":null}]\#(failure)}"#, gate)
            case "GET /api/me/anthropic-models":
                return (200, #"{"status":"ready","models":[{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5","thinking":"adaptive","efforts":["low","medium","high"]}]}"#, gate)
            default:
                return (404, "{}", gate)
            }
        }
        let respond = { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(url: self.request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if let gate {
            DispatchQueue.global().async { gate.wait(); respond() }
        } else {
            respond()
        }
    }

    override func stopLoading() {}

    private static func settingsBody(_ state: State) -> String {
        #"{"model_pref":"\#(state.modelPref)","coach_effort":"\#(state.effort.rawValue)","cursor_model_params":{},"cursor_available":true}"#
    }

    private static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let size = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: size)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
