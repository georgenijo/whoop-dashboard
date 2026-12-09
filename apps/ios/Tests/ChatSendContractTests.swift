import XCTest
@testable import Coach

final class ChatSendContractTests: XCTestCase {
    private static let chatGPT = "chatgpt:chosen-model"
    private static let claude = CoachModelOption.claude.id
    private static let image = PendingChatImage(id: UUID(), jpegData: Data([0xff, 0xd8, 0xff]), width: 1, height: 1)

    private static func expected(_ pref: String) -> CoachExpectedModel {
        CoachExpectedModel(CoachModelPreference(modelPref: pref, effort: .high))
    }

    func testTextAndMultipartCarryTheSubmittedModel() async throws {
        let authorization = "Bearer submitting-account"
        let text = makeService("text").send(threadId: nil, content: "Draft", expectedModel: Self.expected(Self.chatGPT),
                                            authorization: authorization)
        var textEvents = text.makeAsyncIterator()
        let textEvent = try await textEvents.next()
        guard case .done(let textReply, _, _) = textEvent else { return XCTFail("Missing text reply") }
        XCTAssertEqual(textReply, "Accepted text model")

        let multipart = makeService("multipart").send(threadId: 12, content: "Draft", images: [Self.image],
                                                      expectedModel: Self.expected(Self.claude), authorization: authorization)
        var multipartEvents = multipart.makeAsyncIterator()
        let multipartEvent = try await multipartEvents.next()
        guard case .done(let multipartReply, _, _) = multipartEvent else { return XCTFail("Missing multipart reply") }
        XCTAssertEqual(multipartReply, "Accepted multipart model")
    }

    func testHTTPAndSSEExposeTheSameChatGPTProviderFailures() async throws {
        let expectations: [(Int, String, ChatSendFailure)] = [
            (422, "provider_reauthorization_required", .init(message: "Reconnect ChatGPT on your Mac to use your plan in Coach.", actions: [.reconnectChatGPT])),
            (429, "chatgpt_usage_limit", .init(message: "Usage limit", actions: [.viewUsage(URL(string: "https://chatgpt.com/settings/usage")!)])),
        ]
        for (status, reason, expected) in expectations {
            let http = makeService("http-\(status)").send(threadId: nil, content: "Draft", expectedModel: Self.expected(Self.chatGPT))
            var httpEvents = http.makeAsyncIterator()
            do {
                _ = try await httpEvents.next()
                XCTFail("Expected HTTP \(status)")
            } catch let rejection as ChatRequestRejected {
                XCTAssertEqual(rejection.status, status)
                XCTAssertEqual(rejection.payload?.reason, reason)
                XCTAssertEqual(ChatSendErrors.rejected(status: rejection.status, payload: rejection.payload), expected)
                XCTAssertEqual(ChatTurnOutcome.classify(stopped: nil, thrown: rejection, sawDone: false, sawError: false),
                               .rejected(rejection))
            }

            let sse = makeService("sse-\(status)").send(threadId: nil, content: "Draft", expectedModel: Self.expected(Self.chatGPT))
            var sseEvents = sse.makeAsyncIterator()
            let sseEvent = try await sseEvents.next()
            guard case .error(let kind, let message, let origin, let decodedReason, let provider, let decodedStatus) = sseEvent else {
                return XCTFail("Missing SSE error for \(reason)")
            }
            XCTAssertEqual(decodedReason, reason)
            XCTAssertEqual(origin, "user")
            XCTAssertEqual(ChatSendErrors.streamed(kind: kind, message: message, reason: decodedReason,
                                                   origin: origin, provider: provider, status: decodedStatus), expected)
        }
    }

    func testMainAndLegacyConflictPayloadsBothRefuseTheTurn() async throws {
        for mode in ["http-409", "legacy-409"] {
            let stream = makeService(mode).send(threadId: nil, content: "Draft", expectedModel: Self.expected(Self.chatGPT))
            var events = stream.makeAsyncIterator()
            do {
                _ = try await events.next()
                XCTFail("Expected 409")
            } catch APIError.conflict(let code) {
                XCTAssertEqual(code, "model_changed")
                XCTAssertEqual(ChatTurnOutcome.classify(stopped: nil, thrown: APIError.conflict(code: code),
                                                        sawDone: false, sawError: false), .modelChanged)
            }
        }
    }

    func testOldOrAnonymousUnauthorizedRequestCannotClearTheCurrentSession() {
        var request = URLRequest(url: URL(string: "https://coach-test.invalid/api/settings")!)
        XCTAssertFalse(APIClient.matchesAuthorization(request, current: "Bearer new-account"))
        request.setValue("Bearer old-account", forHTTPHeaderField: "Authorization")
        XCTAssertFalse(APIClient.matchesAuthorization(request, current: "Bearer new-account"))
        XCTAssertFalse(APIClient.matchesAuthorization(request, current: nil))
        XCTAssertTrue(APIClient.matchesAuthorization(request, current: "Bearer old-account"))
    }

    func testGenuineImage422KeepsTheImageError() async throws {
        let stream = makeService("invalid-image").send(threadId: 12, content: "Draft", images: [Self.image], expectedModel: Self.expected(Self.claude))
        var events = stream.makeAsyncIterator()
        do {
            _ = try await events.next()
            XCTFail("Expected an image error")
        } catch let rejection as ChatRequestRejected {
            XCTAssertEqual(rejection.status, 422)
            XCTAssertNil(rejection.payload?.reason)
            XCTAssertEqual(ChatSendErrors.rejected(status: rejection.status, payload: rejection.payload),
                           .init(message: "One of the selected images could not be read."))
        }
    }

    @MainActor
    func testSharedConfirmationRequiresRefreshAfterConflict() async {
        let store = CoachModelStore()
        XCTAssertNil(store.confirmedOption)

        await store.load(api: makeAPI("settings"))
        XCTAssertEqual(store.confirmedOption, store.selection.selectedOption)
        XCTAssertEqual(store.confirmedOption?.id, Self.chatGPT)

        store.requireRefresh()
        XCTAssertNil(store.confirmedOption)
        XCTAssertFalse(store.canChoose)
        await store.load(api: makeAPI("updated-settings"), maxAge: 30)
        XCTAssertEqual(store.confirmedOption?.id, "chatgpt:replacement-model")
        XCTAssertFalse(store.canSelectModel(CoachModelOption(id: Self.chatGPT, label: "Old model",
                                                            detail: nil, provider: .chatGPT)))
    }

    @MainActor
    func testRefusedQueuedSendNeverRetriesOnADifferentModel() async {
        let store = CoachModelStore()
        await store.load(api: makeAPI("settings"))
        var attempts: [String] = []
        let result = await ChatSendFlow.run(store: store, submittedModelPref: Self.chatGPT, fromQueue: true) { expected in
            attempts.append(expected?.modelPref ?? "")
            await store.load(api: self.makeAPI("updated-settings"), force: true)
            return .modelChanged
        }

        XCTAssertEqual(result, .modelChanged)
        XCTAssertEqual(attempts, [Self.chatGPT])
        XCTAssertEqual(store.confirmedOption?.id, "chatgpt:replacement-model")
    }

    @MainActor
    func testDirectSendDoesNotRetryAcrossTheChatGPTProviderBoundary() async {
        for (initial, updated, submitted) in [
            ("settings", "claude-settings", Self.chatGPT),
            ("claude-settings", "settings", Self.claude),
        ] {
            let store = CoachModelStore()
            await store.load(api: makeAPI(initial))
            var attempts: [String] = []
            let result = await ChatSendFlow.run(store: store, submittedModelPref: submitted) { expected in
                attempts.append(expected?.modelPref ?? "")
                await store.load(api: self.makeAPI(updated), force: true)
                return .modelChanged
            }
            XCTAssertNotEqual(store.confirmedOption?.id, submitted)
            XCTAssertEqual(result, .modelChanged)
            XCTAssertEqual(attempts, [submitted])
        }
    }

    func testFailedDraftKeepsAttachmentsAndQueueRequiresExplicitModelConfirmation() {
        let draft = ChatDraft(text: "Keep this draft", images: [Self.image])
        let failed = ChatSubmission(draft: draft, modelPref: Self.chatGPT)
        var queue = ChatSendQueue<ChatSubmission>()

        XCTAssertEqual(queue.restoreFailed(failed, fromQueue: false, composerIsEmpty: true), draft)
        XCTAssertTrue(queue.isEmpty)

        let following = ChatSubmission(draft: .init(text: "Follow-up", images: []), modelPref: Self.chatGPT)
        queue.enqueue(following)
        XCTAssertNil(queue.restoreFailed(failed, fromQueue: true, composerIsEmpty: false))
        XCTAssertTrue(queue.isHalted)
        XCTAssertEqual(queue.items.map(\.payload), [failed, following])
        XCTAssertTrue(queue.firstNeedsModelConfirmation(currentModelPref: Self.claude))
        XCTAssertFalse(queue.firstNeedsModelConfirmation(currentModelPref: Self.chatGPT))

        XCTAssertFalse(queue.confirmModel(Self.claude, forFirst: queue.items[1].id))
        let firstID = queue.items[0].id
        XCTAssertTrue(queue.confirmModel(Self.claude, forFirst: firstID))
        XCTAssertEqual(queue.items.map(\.payload), [.init(draft: draft, modelPref: Self.claude), following])
        XCTAssertTrue(queue.isHalted)
    }

    private func makeService(_ mode: String) -> ChatService {
        ChatService(api: makeAPI(mode))
    }

    private func makeAPI(_ mode: String) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChatSendContractProtocol.self]
        return APIClient(baseURL: URL(string: "https://\(mode).coach.test")!,
                         session: URLSession(configuration: configuration))
    }
}

private final class ChatSendContractProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let host = request.url?.host,
           ["settings.coach.test", "updated-settings.coach.test", "claude-settings.coach.test"].contains(host),
           request.httpMethod == "GET" {
            let model = host == "updated-settings.coach.test" ? "replacement-model" : "chosen-model"
            let pref = host == "claude-settings.coach.test" ? CoachModelOption.claude.id : "chatgpt:\(model)"
            switch request.url?.path {
            case "/api/settings":
                return respond(status: 200, body: #"{"model_pref":"\#(pref)","coach_effort":"high","cursor_available":false}"#)
            case "/api/me/chatgpt-models":
                return respond(status: 200, body: #"{"status":"ready","models":[{"id":"\#(model)","display_name":"ChatGPT Model"}]}"#)
            case "/api/me/anthropic-models", "/api/me/cursor-models":
                return respond(status: 200, body: #"{"status":"not_configured","models":[]}"#)
            default: return rejectRequest()
            }
        }
        guard let url = request.url, url.path == "/api/chat", url.query == "stream=true", request.httpMethod == "POST",
              let mode = url.host?.split(separator: ".").first, let body = requestBody
        else { return rejectRequest() }

        switch mode {
        case "text", "http-409", "legacy-409", "http-422", "http-429", "sse-422", "sse-429":
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json",
                  let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
                  let expected = json["expected_model"] as? [String: String],
                  expected == ["model_pref": "chatgpt:chosen-model", "coach_effort": "high"],
                  json["model_pref"] == nil, json["thread_id"] is NSNull,
                  json["messages"] as? [[String: String]] == [["role": "user", "content": "Draft"]]
            else { return rejectRequest() }
        case "multipart", "invalid-image":
            let form = String(decoding: body, as: UTF8.self)
            guard request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true,
                  let expectedField = form.components(separatedBy: "name=\"expected_model\"\r\n\r\n").last,
                  let expectedData = expectedField.components(separatedBy: "\r\n").first?.data(using: .utf8),
                  let expected = (try? JSONSerialization.jsonObject(with: expectedData)) as? [String: String],
                  expected == ["model_pref": CoachModelOption.claude.id, "coach_effort": "high"],
                  !form.contains("name=\"model_pref\""),
                  form.contains("name=\"thread_id\"\r\n\r\n12\r\n"),
                  form.contains("name=\"message\"\r\n\r\nDraft\r\n"),
                  form.contains("name=\"images\"; filename=\"image-1.jpg\""),
                  body.range(of: Data([0xff, 0xd8, 0xff])) != nil
            else { return rejectRequest() }
        default:
            return rejectRequest()
        }

        switch mode {
        case "text", "multipart":
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer submitting-account" else {
                return rejectRequest()
            }
            respond(status: 200, body: "event: done\ndata: {\"reply\":\"Accepted \(mode) model\"}\n\n")
        case "http-409":
            respond(status: 409, body: #"{"code":"model_changed"}"#)
        case "invalid-image":
            respond(status: 422, body: #"{"error":"Invalid JPEG","code":"invalid_image"}"#)
        default:
            guard let status = Int(mode.suffix(3)) else { return rejectRequest() }
            let kind: String
            let reason: String
            let message: String
            switch status {
            case 409:
                kind = "upstream_error"
                reason = "model_changed"
                message = "Your Coach model changed on another device. Choose a model and send again."
            case 422:
                kind = "upstream_error"
                reason = "provider_reauthorization_required"
                message = "Reconnect on your Mac."
            case 429:
                kind = "quota_exceeded"
                reason = "chatgpt_usage_limit"
                message = "Usage limit"
            default:
                return rejectRequest()
            }
            let isSSE = mode.hasPrefix("sse-")
            var payload = ["kind": kind, "reason": reason, isSSE ? "message" : "error": message]
            if isSSE { payload["origin"] = "user" }
            guard let encoded = try? JSONEncoder().encode(payload) else { return rejectRequest() }
            let json = String(decoding: encoded, as: UTF8.self)
            respond(status: isSSE ? 200 : status, body: isSSE ? "event: error\ndata: \(json)\n\n" : json)
        }
    }

    override func stopLoading() {}

    private func rejectRequest() {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotDecodeContentData))
    }

    private func respond(status: Int, body: String) {
        let contentType = status == 200 && request.httpMethod == "POST" ? "text/event-stream" : "application/json"
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private var requestBody: Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 256)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return result }
            if count < 0 { return nil }
            result.append(contentsOf: buffer.prefix(count))
        }
    }
}
