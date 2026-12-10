import XCTest
@testable import Coach

final class CoachAccountTests: XCTestCase {
    func testInstructionsUseOnlyCustomInstructionField() throws {
        let encoded = try JSONEncoder().encode(InstructionSettings(systemPrompt: "Prefer morning training."))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        XCTAssertEqual(object, ["system_prompt": "Prefer morning training."])
    }

    func testInstructionsSaveNeverEncodesDistanceUnit() throws {
        let encoded = try JSONEncoder().encode(InstructionSettings(systemPrompt: "x"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["distance_unit"])
    }

    func testSettingsDecodeWithAndWithoutDistanceUnit() throws {
        let older = try JSONDecoder().decode(InstructionSettings.self, from: Data(#"{"system_prompt":"a"}"#.utf8))
        XCTAssertNil(older.distanceUnit)
        XCTAssertEqual(CoachDistanceUnit(serverValue: older.distanceUnit), .kilometers)

        let current = try JSONDecoder().decode(
            InstructionSettings.self,
            from: Data(#"{"system_prompt":"a","distance_unit":"mi","model_pref":"x"}"#.utf8)
        )
        XCTAssertEqual(CoachDistanceUnit(serverValue: current.distanceUnit), .miles)
        XCTAssertEqual(CoachDistanceUnit(serverValue: "furlongs"), .kilometers)
    }

    func testDistanceUnitUpdateEncodesOnlyServerKey() throws {
        let encoded = try JSONEncoder().encode(DistanceUnitUpdate(distanceUnit: CoachDistanceUnit.miles.rawValue))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        XCTAssertEqual(object, ["distance_unit": "mi"])
    }

    func testProviderStatusRequiresOnlyMaskedInformation() throws {
        let state = try JSONDecoder().decode(ProviderKeyState.self, from: Data("""
        {"present":true,"masked":"sk-ant-…1234","fallback_available":false}
        """.utf8))
        XCTAssertTrue(state.present)
        XCTAssertEqual(state.masked, "sk-ant-…1234")
        XCTAssertFalse(state.fallbackAvailable)
    }

    func testThreadDeletionAcceptsNoContentResponse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ThreadDeleteProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)
        let _: APIEmptyResponse = try await api.delete("/api/threads/42")
    }
}

/// Unsaved instructions can't be lost: leaving saves them, and what can't be
/// saved comes back.
final class InstructionsDraftTests: XCTestCase {
    private var defaults: UserDefaults!
    private var draft: InstructionsDraft!
    private let suite = "InstructionsDraftTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        draft = InstructionsDraft(defaults: defaults)
        InstructionsSaveProtocol.reset()
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func api() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [InstructionsSaveProtocol.self]
        return APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: URLSession(configuration: configuration))
    }

    func testLeavingWithEditsSavesThem() {
        XCTAssertEqual(InstructionsDraft.leaving(text: "I play soccer on Thursdays", saved: "", loaded: true),
                       .save("I play soccer on Thursdays"))
        // Clearing the box is an edit too.
        XCTAssertEqual(InstructionsDraft.leaving(text: "", saved: "Keep it short.", loaded: true), .save(""))
    }

    func testLeavingUnchangedOrUnloadedSendsNothing() {
        XCTAssertEqual(InstructionsDraft.leaving(text: "same", saved: "same", loaded: true), .nothing)
        // The saved text never arrived: the empty editor must not overwrite it.
        XCTAssertEqual(InstructionsDraft.leaving(text: "", saved: "", loaded: false), .nothing)
        XCTAssertEqual(InstructionsDraft.leaving(text: "typed", saved: "", loaded: false), .nothing)
    }

    func testADraftThatWasPutBackIsNotSentUnlessThePersonTouchesIt() {
        // Opened with a restored draft and left as it came back: nothing is
        // sent, so merely opening the page never saves an old draft.
        XCTAssertEqual(InstructionsDraft.leaving(text: "old draft", saved: "", loaded: true, restored: "old draft"),
                       .nothing)
        // Edited after it came back: saved on leaving like any other edit.
        XCTAssertEqual(InstructionsDraft.leaving(text: "old draft, plus", saved: "", loaded: true, restored: "old draft"),
                       .save("old draft, plus"))
        // The note only promises a save on leaving when leaving does save.
        XCTAssertFalse(InstructionsDraft.note(text: "old draft", restored: "old draft").contains("when you leave"))
        XCTAssertTrue(InstructionsDraft.note(text: "old draft, plus", restored: "old draft").contains("when you leave"))
        XCTAssertTrue(InstructionsDraft.note(text: "typed", restored: nil).contains("when you leave"))
        XCTAssertTrue(InstructionsDraft.restoredNote.contains("discard"))
    }

    func testARestoredDraftShowsOneNoteBeforeAndAfterItIsEdited() {
        // As it came back: "Save to keep them", and no promise about leaving.
        XCTAssertEqual(InstructionsDraft.restoredNote(text: "old draft", restored: "old draft"),
                       InstructionsDraft.restoredNote)
        XCTAssertFalse(InstructionsDraft.note(text: "old draft", restored: "old draft").contains("when you leave"))
        // Edited: leaving saves it, so only that is said.
        XCTAssertNil(InstructionsDraft.restoredNote(text: "old draft, plus", restored: "old draft"))
        XCTAssertTrue(InstructionsDraft.note(text: "old draft, plus", restored: "old draft").contains("when you leave"))
        // A page that opened with what Coach has never shows the restored note.
        XCTAssertNil(InstructionsDraft.restoredNote(text: "typed", restored: nil))
    }

    func testTheDraftGoesWithTheAccount() {
        draft.keep("I play soccer on Thursdays")
        // Sign-out, an expired session, the demo starting or ending.
        InstructionsDraft.forgetAccount(defaults: defaults)
        XCTAssertNil(draft.text)
        XCTAssertNil(draft.restoring(over: ""), "the next account must not be offered this text")
    }

    func testTextOverTheLimitIsKeptAsADraftInsteadOfBeingSent() {
        let long = String(repeating: "x", count: InstructionsDraft.limit + 1)
        XCTAssertFalse(InstructionsDraft.fits(long))
        XCTAssertTrue(InstructionsDraft.fits(String(long.dropLast())))
        XCTAssertEqual(InstructionsDraft.leaving(text: long, saved: "", loaded: true), .keepDraft)
    }

    func testTheDraftFollowsTheEditorAndGoesWhenItMatchesTheServer() {
        draft.track("I play soc", saved: "")
        XCTAssertEqual(draft.text, "I play soc")
        draft.track("I play soccer", saved: "")
        XCTAssertEqual(draft.restoring(over: ""), "I play soccer")
        // Typed back to what is saved: nothing to restore.
        draft.track("", saved: "")
        XCTAssertNil(draft.text)
        // A draft the server already holds is stale.
        draft.keep("Keep it short.")
        XCTAssertNil(draft.restoring(over: "Keep it short."))
        XCTAssertNil(draft.text)
    }

    @MainActor
    func testASaveSendsTheTextAndClearsTheDraft() async {
        draft.keep("I play soccer on Thursdays")
        let changed = expectation(forNotification: .coachSettingsDidChange, object: nil)
        let saved = await InstructionsSaver.save("I play soccer on Thursdays", api: api(), draft: draft)
        XCTAssertEqual(saved, "I play soccer on Thursdays")
        XCTAssertEqual(InstructionsSaveProtocol.sent, ["I play soccer on Thursdays"])
        XCTAssertNil(draft.text)
        await fulfillment(of: [changed], timeout: 2)
    }

    @MainActor
    func testAFailedSaveKeepsTheDraftForTheNextVisit() async {
        InstructionsSaveProtocol.fails = true
        draft.keep("I play soccer on Thursdays")
        let saved = await InstructionsSaver.save("I play soccer on Thursdays", api: api(), draft: draft)
        XCTAssertNil(saved)
        XCTAssertEqual(draft.restoring(over: ""), "I play soccer on Thursdays")
    }

    @MainActor
    func testASaveDoesNotClearNewerTyping() async {
        // The person came back and typed more while the save was in flight.
        draft.keep("I play soccer on Thursdays and Sundays")
        _ = await InstructionsSaver.save("I play soccer on Thursdays", api: api(), draft: draft)
        XCTAssertEqual(draft.text, "I play soccer on Thursdays and Sundays")
    }
}

private final class InstructionsSaveProtocol: URLProtocol {
    nonisolated(unsafe) static var sent: [String] = []
    nonisolated(unsafe) static var fails = false

    static func reset() {
        sent = []
        fails = false
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.httpMethod == "POST", request.url?.path == "/api/settings", !Self.fails else {
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        let prompt = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["system_prompt"] as? String ?? ""
        Self.sent.append(prompt)
        let answer = try? JSONSerialization.data(withJSONObject: ["system_prompt": prompt])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class ThreadDeleteProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.httpMethod == "DELETE", request.url?.path == "/api/threads/42" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
