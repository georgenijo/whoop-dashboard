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

    /// What ChatView's send does: `ChatSendFlow` with a real `ChatService`
    /// request per try. `beforeFirstRequest` runs after the gate passed and
    /// before the first request goes out.
    private func sendLikeTheChat(
        _ store: CoachModelStore,
        images: [PendingChatImage] = [],
        timeout: TimeInterval = ChatSendGate.timeout,
        beforeFirstRequest: (() async throws -> Void)? = nil
    ) async -> ChatSendFlow.Result {
        var tries = 0
        return await ChatSendFlow.run(store: store, timeout: timeout) { expected in
            tries += 1
            if tries == 1, let beforeFirstRequest { try? await beforeFirstRequest() }
            do {
                let stream = ChatService(api: api).send(threadId: nil, content: "How was my week?",
                                                        images: images, expectedModel: expected)
                for try await _ in stream {}
            } catch {
                if ChatTurnOutcome.classify(stopped: nil, thrown: error, sawDone: false, sawError: false) == .modelChanged {
                    return .modelChanged
                }
            }
            return .sent
        }
    }

    /// Stop for `sendWithStop`, as ChatView has it: during the wait it ends
    /// only the wait and pauses the queue; during a request it fixes the plan
    /// and cancels. Either way it cancels the task that runs the whole send.
    @MainActor private final class StopButton {
        var stopState = ChatStopState()
        var queue = ChatSendQueue<String>()
        var task: Task<ChatSendFlow.Result, Never>?
        var waiting = false
        var outcomes: [ChatTurnOutcome] = []
        /// Pressed as the server's answer arrives, before it is classified.
        var pressAsTheAnswerArrives = false

        func press() {
            if waiting {
                queue.pause()
                task?.cancel()
                return
            }
            guard stopState.stop(queue: &queue) != nil else { return }
            task?.cancel()
        }
    }

    /// ChatView's send with its Stop: `ChatSendFlow` with each try classified
    /// as `sendAttempt` does, in thread 5, and one task over the whole send.
    private func sendWithStop(
        _ store: CoachModelStore,
        _ stop: StopButton,
        beforeFirstRequest: (() async throws -> Void)? = nil
    ) -> Task<ChatSendFlow.Result, Never> {
        let api = self.api!
        let task = Task { @MainActor () -> ChatSendFlow.Result in
            var tries = 0
            return await ChatSendFlow.run(store: store, waiting: { stop.waiting = $0 }) { expected in
                tries += 1
                if tries == 1, let beforeFirstRequest { try? await beforeFirstRequest() }
                let turn = UUID()
                stop.stopState.turnStarted(turn, threadId: 5, baselineMessageId: nil)
                defer { stop.stopState.turnEnded(turn) }
                var thrown: Error?
                do {
                    let stream = ChatService(api: api).send(threadId: 5, content: "How was my week?",
                                                            images: [], expectedModel: expected)
                    for try await _ in stream {}
                } catch {
                    thrown = error
                }
                if stop.pressAsTheAnswerArrives { stop.press() }
                let outcome = ChatTurnOutcome.classify(stopped: stop.stopState.plan(for: turn), thrown: thrown,
                                                       sawDone: false, sawError: false)
                stop.outcomes.append(outcome)
                switch outcome {
                case .modelChanged: return .modelChanged
                case .refusedAfterStop: return .stopped
                default: return .sent
                }
            }
        }
        stop.task = task
        return task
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
        let result = await sent
        _ = await (reasoning, switchModel)

        XCTAssertEqual(result, .sent)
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
        let result = await sent
        _ = await switchModel

        XCTAssertEqual(result, .modelNotSaved, "not sent on the old model")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0)
        XCTAssertEqual(store.selection.modelPref, claude, "the mark is back on the saved model")
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(ChatSendGate.modelNotSaved.contains("wasn’t sent"))
    }

    func testASendWithNothingSavingGoesAtOnceNamingTheModel() async throws {
        let store = await loadedStore()
        let result = await sendLikeTheChat(store)
        XCTAssertEqual(result, .sent)
        XCTAssertEqual(ModelServer.count("POST /api/settings"), 0)
        XCTAssertEqual(ModelServer.chatSentWithModels, [claude])
        XCTAssertEqual(ModelServer.chatExpectedModels, [claude])
    }

    /// The re-check's interleaving: the gate passes on Claude, then a switch
    /// to Cursor reaches the server before the chat request does.
    func testAChangeAfterTheGateIsRefusedAndResentOnceOnTheShownModel() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        ModelServer.hold("POST /api/settings")
        var switching: Task<Void, Never>?
        let result = await sendLikeTheChat(store) { [self] in
            switching = Task { await store.selectModel(cursorOption, api: self.api) }
            try await waitForRequests("POST /api/settings", count: 1)
            XCTAssertTrue(store.isSaving)
            // The save's answer arrives once the refused request is back.
            Task {
                while ModelServer.count("POST /api/chat") < 1 { try? await Task.sleep(for: .milliseconds(5)) }
                ModelServer.releaseAll()
            }
        }
        await switching?.value

        XCTAssertEqual(result, .sent)
        XCTAssertEqual(ModelServer.chatExpectedModels, [claude, cursor])
        XCTAssertEqual(ModelServer.chatSentWithModels, [cursor], "no turn ran on the wrong model")
        XCTAssertEqual(store.selection.modelPref, cursor)
    }

    func testAModelChangedElsewhereIsHandedBackNotResentInALoop() async throws {
        let store = await loadedStore()
        // Another device saved Cursor; this phone still shows Claude.
        ModelServer.state.modelPref = cursor
        let result = await sendLikeTheChat(store)
        XCTAssertEqual(result, .modelChanged)
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 2, "one automatic resend, then it stops")
        XCTAssertEqual(ModelServer.chatSentWithModels, [])
    }

    func testAServerWithoutTheCheckGetsOneRequest() async throws {
        let store = await loadedStore()
        ModelServer.ignoresExpectedModel = true
        let result = await sendLikeTheChat(store)
        XCTAssertEqual(result, .sent)
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 1)
    }

    func testAPhotoMessageNamesTheModelToo() async throws {
        let store = await loadedStore()
        ModelServer.state.modelPref = cursor
        let photo = PendingChatImage(id: UUID(), jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]), width: 1, height: 1)
        let result = await sendLikeTheChat(store, images: [photo])
        XCTAssertEqual(result, .modelChanged, "the multipart request carried the model and was refused")
        XCTAssertEqual(ModelServer.chatExpectedModels, [claude, claude])
    }

    // MARK: The wait can be stopped

    func testStopAsTheServerRefusesHandsTheMessageBackAndSendsNothingMore() async throws {
        let store = await loadedStore()
        // Another device saved Cursor, so the request is refused; Stop lands
        // as the refusal comes back.
        ModelServer.state.modelPref = cursor
        let stop = StopButton()
        stop.pressAsTheAnswerArrives = true
        let result = await sendWithStop(store, stop).value

        XCTAssertEqual(result, .cancelled, "the draft goes back quietly, not as a sent message")
        XCTAssertEqual(stop.outcomes, [.refusedAfterStop], "not a stopped turn to re-read")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 1, "no automatic resend after Stop")
        XCTAssertEqual(ModelServer.chatSentWithModels, [], "nothing ran")
        XCTAssertTrue(stop.queue.isHalted, "the queue is paused")
    }

    /// The model changes after the gate (a save held), so the first try is
    /// refused and the send waits for that save before resending.
    private func refusedThenWaiting(_ store: CoachModelStore, _ stop: StopButton) async throws
        -> (Task<ChatSendFlow.Result, Never>, Task<Void, Never>) {
        let cursorOption = try option(cursor, in: store)
        ModelServer.hold("POST /api/settings")
        var switching: Task<Void, Never>?
        let sending = sendWithStop(store, stop) { [self] in
            switching = Task { await store.selectModel(cursorOption, api: self.api) }
            try await waitForRequests("POST /api/settings", count: 1)
            // Another device had already saved Cursor: refused at once.
            ModelServer.state.modelPref = cursor
        }
        try await waitForRequests("POST /api/chat", count: 1)
        for _ in 0..<200 where !stop.waiting { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(stop.waiting, "waiting for the save before the resend")
        return (sending, try XCTUnwrap(switching))
    }

    func testStopDuringTheResendWaitHandsTheMessageBackAndSendsNothingMore() async throws {
        let store = await loadedStore()
        let stop = StopButton()
        let (sending, switching) = try await refusedThenWaiting(store, stop)

        stop.press()
        let result = await sending.value
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(stop.queue.isHalted || stop.queue.isEmpty)
        ModelServer.releaseAll()
        await switching.value
        XCTAssertEqual(ModelServer.state.modelPref, cursor, "the save itself carried on")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 1, "no second request after Stop")
    }

    func testLeavingDuringTheResendWaitSendsNothingMore() async throws {
        let store = await loadedStore()
        let stop = StopButton()
        let (sending, switching) = try await refusedThenWaiting(store, stop)

        // Leaving the conversation cancels the send without pressing Stop.
        sending.cancel()
        let result = await sending.value
        XCTAssertEqual(result, .cancelled)
        ModelServer.releaseAll()
        await switching.value
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 1)
    }

    func testStopDuringTheResendIsAnOrdinaryStop() async throws {
        let store = await loadedStore()
        let stop = StopButton()
        let (sending, switching) = try await refusedThenWaiting(store, stop)
        // The save lands and the resend goes out, and is held there.
        ModelServer.hold("POST /api/chat")
        ModelServer.releaseAll()
        await switching.value
        try await waitForRequests("POST /api/chat", count: 2)

        stop.press()
        let result = await sending.value
        XCTAssertEqual(result, .sent, "the turn was accepted, so it is handled as a stopped turn")
        XCTAssertEqual(stop.outcomes, [.modelChanged, .stopped(.reread(threadId: 5))])
        XCTAssertEqual(ModelServer.chatExpectedModels, [claude, cursor])
        ModelServer.releaseAll()
    }

    func testStoppingTheWaitEndsItAtOnceAndTheSaveCarriesOn() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        ModelServer.hold("POST /api/settings")
        async let switchModel: Void = store.selectModel(cursorOption, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        let sending = Task { await sendLikeTheChat(store) }
        try await Task.sleep(for: .milliseconds(30))
        // Stop (or leaving the conversation) cancels the sending task.
        sending.cancel()
        let result = await sending.value
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(store.isSaving, "ended while the save is still held")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0)

        ModelServer.releaseAll()
        _ = await switchModel
        XCTAssertEqual(ModelServer.state.modelPref, cursor, "the save itself wasn't cancelled")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0, "and the message never went out")
    }

    func testAWaitThatRunsTooLongIsHandledLikeAFailedSave() async throws {
        let store = await loadedStore()
        let cursorOption = try option(cursor, in: store)
        ModelServer.hold("POST /api/settings")
        async let switchModel: Void = store.selectModel(cursorOption, api: api)
        try await waitForRequests("POST /api/settings", count: 1)
        let started = Date()
        let result = await sendLikeTheChat(store, timeout: 0.2)
        XCTAssertEqual(result, .modelNotSaved)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "ended by its own limit, not the save's")
        XCTAssertEqual(ModelServer.count("POST /api/chat"), 0)
        ModelServer.releaseAll()
        _ = await switchModel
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
    nonisolated(unsafe) private static var _chatExpectedModels: [String] = []
    /// An older server: takes `expected_model` and ignores it.
    nonisolated(unsafe) static var ignoresExpectedModel = false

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
    /// `expected_model.model_pref` of each /api/chat, refused or not.
    static var chatExpectedModels: [String] { lock.withLock { _chatExpectedModels } }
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
            _chatExpectedModels = []
            ignoresExpectedModel = false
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
        let rawBody = Self.bodyData(of: request)
        let sent = rawBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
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
                // As the server does: refuse a turn naming a model it hasn't saved.
                if let expected = Self.expectedModel(in: self.request, body: rawBody) {
                    Self._chatExpectedModels.append(expected["model_pref"] as? String ?? "")
                    let matches = expected["model_pref"] as? String == Self._state.modelPref
                        && (expected["cursor_params"] != nil
                            || expected["coach_effort"] as? String == Self._state.effort.rawValue)
                    if !matches && !Self.ignoresExpectedModel {
                        return (409, #"{"error":"Your model changed while sending.","code":"model_changed"}"#, gate)
                    }
                }
                Self._chatSentWithModels.append(Self._state.modelPref)
                return (200, "", gate)
            case "GET /api/me/chatgpt-models":
                return (404, "{}", gate)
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

    /// `expected_model` from a JSON body or a multipart field.
    private static func expectedModel(in request: URLRequest, body: Data?) -> [String: Any]? {
        guard let body else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            return json["expected_model"] as? [String: Any]
        }
        let text = String(decoding: body, as: UTF8.self)
        guard let name = text.range(of: "name=\"expected_model\"\r\n\r\n"),
              let end = text.range(of: "\r\n", range: name.upperBound..<text.endIndex)
        else { return nil }
        let field = Data(text[name.upperBound..<end.lowerBound].utf8)
        return try? JSONSerialization.jsonObject(with: field) as? [String: Any]
    }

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
