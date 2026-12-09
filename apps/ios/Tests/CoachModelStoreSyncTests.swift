import XCTest
@testable import Coach

/// Several `CoachModelStore`s are alive at once (an open chat's model line,
/// Settings); a save in one must reach the others, and an older answer must
/// never overwrite a newer one.
@MainActor
final class CoachModelStoreSyncTests: XCTestCase {
    private var session: URLSession!
    private var api: APIClient!
    override func setUp() async throws {
        CoachModelSelectionCache.reset()
        ModelSettingsStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelSettingsStub.self]
        session = URLSession(configuration: configuration)
        api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)
    }

    override func tearDown() async throws {
        CoachModelSelectionCache.reset()
        session.invalidateAndCancel()
    }

    private func selection(_ modelPref: String) -> CoachModelSelection {
        var selection = CoachModelSelection.fallback
        selection.modelPref = modelPref
        selection.anthropicStatus = .ready
        selection.anthropicModels = [AnthropicCoachModel(id: "claude-sonnet-5-5", displayName: "Sonnet 5.5",
                                                         thinking: "adaptive", efforts: [.low, .medium, .high])]
        selection.cursorStatus = .ready
        selection.cursorModels = [CursorCoachModel(id: "composer-2.5", displayName: "Composer 2.5", description: nil)]
        return selection
    }

    func testASaveInSettingsReachesTheOpenChatAndItCanSwitchBack() async throws {
        let claude = "anthropic:claude-sonnet-5-5"
        let cursor = "cursor:composer-2.5"
        let chat = CoachModelStore(cache: selection(claude))
        let settings = CoachModelStore(cache: selection(claude))

        let cursorOption = try XCTUnwrap(settings.selection.options.first { $0.id == cursor })
        await settings.selectModel(cursorOption, api: api)
        XCTAssertEqual(settings.selection.modelPref, cursor)
        XCTAssertEqual(chat.selection.modelPref, cursor, "the open chat still shows the replaced model")

        // Choosing Claude in the chat is a real change again, and is saved.
        let claudeOption = try XCTUnwrap(chat.selection.options.first { $0.id == claude })
        await chat.selectModel(claudeOption, api: api)
        XCTAssertEqual(ModelSettingsStub.savedModelPrefs, [cursor, claude])
        XCTAssertEqual(chat.selection.modelPref, claude)
        XCTAssertEqual(settings.selection.modelPref, claude)
    }

    func testAFailedSaveChangesNoOtherStore() async throws {
        let claude = "anthropic:claude-sonnet-5-5"
        let chat = CoachModelStore(cache: selection(claude))
        let settings = CoachModelStore(cache: selection(claude))
        ModelSettingsStub.failSaves = true
        let cursorOption = try XCTUnwrap(settings.selection.options.first { $0.id == "cursor:composer-2.5" })
        await settings.selectModel(cursorOption, api: api)
        XCTAssertEqual(settings.selection.modelPref, claude)
        XCTAssertEqual(chat.selection.modelPref, claude)
    }

    func testARecheckStartedDuringASlowerRefreshWins() async throws {
        let store = CoachModelStore(cache: selection("anthropic:claude-sonnet-5-5"))
        // The quiet refresh's answer arrives last and is out of date.
        ModelSettingsStub.settingsAnswers = [("cursor:composer-2.5", 0.4), ("anthropic:claude-sonnet-5-5", 0)]
        async let older: Void = store.load(api: api)
        try await Task.sleep(for: .milliseconds(50))
        await store.load(api: api, force: true)
        _ = await older
        XCTAssertEqual(store.selection.modelPref, "anthropic:claude-sonnet-5-5")
        XCTAssertFalse(store.isLoading)
    }

    func testARefreshThatRacedASaveElsewhereKeepsTheSavedChoice() async throws {
        let claude = "anthropic:claude-sonnet-5-5"
        let cursor = "cursor:composer-2.5"
        let chat = CoachModelStore(cache: selection(claude))
        let settings = CoachModelStore(cache: selection(claude))
        // The chat's refresh (a reply just ended) answers with the old model,
        // after Settings saved the new one.
        ModelSettingsStub.settingsAnswers = [(claude, 0.4)]
        async let refresh: Void = chat.load(api: api, maxAge: 0)
        try await Task.sleep(for: .milliseconds(50))
        let cursorOption = try XCTUnwrap(settings.selection.options.first { $0.id == cursor })
        await settings.selectModel(cursorOption, api: api)
        _ = await refresh
        XCTAssertEqual(chat.selection.modelPref, cursor)
        XCTAssertEqual(CoachModelSelectionCache.latest?.modelPref, cursor)
    }

    func testAReplyEndingIsWhenTheModelLineRefreshes() {
        XCTAssertTrue(CoachModelPicker.turnEnded(wasSending: true, isSending: false))
        XCTAssertFalse(CoachModelPicker.turnEnded(wasSending: false, isSending: true))
        XCTAssertFalse(CoachModelPicker.turnEnded(wasSending: false, isSending: false))
    }
}

/// Answers the settings and catalog routes; a POST to /api/settings echoes
/// the saved model.
private final class ModelSettingsStub: URLProtocol {
    nonisolated(unsafe) static var savedModelPrefs: [String] = []
    nonisolated(unsafe) static var failSaves = false
    /// Model and delay for each GET /api/settings, in order; then "fallback".
    nonisolated(unsafe) static var settingsAnswers: [(String, TimeInterval)] = []
    private static let lock = NSLock()

    static func reset() {
        lock.withLock {
            savedModelPrefs = []
            failSaves = false
            settingsAnswers = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        var status = 200
        var body = "{}"
        var delay: TimeInterval = 0
        switch (request.httpMethod ?? "GET", path) {
        case ("POST", "/api/settings"):
            let sent = Self.bodyData(of: request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let model = sent?["model_pref"] as? String
            Self.lock.withLock {
                if Self.failSaves { status = 500 } else if let model { Self.savedModelPrefs.append(model) }
            }
            body = Self.settings(model ?? "anthropic:claude-sonnet-5-5")
        case ("GET", "/api/settings"):
            let answer = Self.lock.withLock { Self.settingsAnswers.isEmpty ? nil : Self.settingsAnswers.removeFirst() }
            body = Self.settings(answer?.0 ?? "anthropic:claude-sonnet-5-5")
            delay = answer?.1 ?? 0
        case ("GET", "/api/me/cursor-models"):
            body = #"{"status":"ready","models":[{"id":"composer-2.5","display_name":"Composer 2.5","description":null}]}"#
        case ("GET", "/api/me/anthropic-models"):
            body = #"{"status":"ready","models":[{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5","thinking":"adaptive","efforts":["low","medium","high"]}]}"#
        default:
            status = 404
        }
        let respond = { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(url: self.request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: respond)
        } else {
            respond()
        }
    }

    override func stopLoading() {}

    private static func settings(_ model: String) -> String {
        #"{"model_pref":"\#(model)","coach_effort":"high","cursor_model_params":{},"cursor_available":true}"#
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
