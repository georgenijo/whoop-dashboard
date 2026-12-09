import XCTest
@testable import Coach

final class CoachModelSelectionTests: XCTestCase {
    func testEffectiveEffortMatchesServerWithoutChangingSavedPreference() throws {
        let catalog = try JSONDecoder().decode(AnthropicModelCatalogPayload.self, from: Data(#"{"status":"ready","models":[{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5","thinking":"adaptive","efforts":["low","medium","high"],"max_tokens":64000}]}"#.utf8))
        var selection = CoachModelSelection.fallback
        selection.modelPref = "anthropic:claude-sonnet-5-5"
        selection.anthropicModels = catalog.models
        selection.effort = .off
        XCTAssertEqual(selection.effectiveEffort, .high)
        XCTAssertEqual(selection.effort, .off)
        selection.effort = .max
        XCTAssertEqual(selection.effectiveEffort, .high)
        selection.effort = .medium
        XCTAssertEqual(selection.effectiveEffort, .medium)
    }

    func testAnthropicCatalogPreservesServerCapabilities() throws {
        let catalog = try JSONDecoder().decode(AnthropicModelCatalogPayload.self, from: Data("""
        {"status":"ready","models":[{"id":"claude-sonnet-5-5","display_name":"Claude Sonnet 5.5","thinking":"adaptive","efforts":["medium","high"]}]}
        """.utf8))
        let selection = CoachModelSelection(
            modelPref: "anthropic:claude-sonnet-5-5", effort: .off,
            cursorStatus: .notConfigured, cursorModels: [],
            anthropicStatus: catalog.status, anthropicModels: catalog.models
        )
        XCTAssertEqual(selection.selectedOption.label, "Claude Sonnet 5.5")
        XCTAssertEqual(selection.supportedEfforts, [.medium, .high])
        XCTAssertFalse(selection.supportedEfforts.contains(.off))
        XCTAssertEqual(selection.options.count, 1)
    }

    func testCatalogFailureDoesNotAdvertiseInventedModelsOrEfforts() {
        let selection = CoachModelSelection(
            modelPref: "anthropic:claude-sonnet-5-5", effort: .high,
            cursorStatus: .unavailable, cursorModels: []
        )
        XCTAssertEqual(selection.options.map(\.id), ["anthropic:claude-sonnet-5-5"])
        XCTAssertEqual(selection.triggerLabel, "Sonnet 5.5")
        XCTAssertTrue(selection.supportedEfforts.isEmpty)
    }

    func testEffortLabelsMatchSupportedServerValues() {
        XCTAssertEqual(
            CoachEffort.allCases.map(\.rawValue),
            ["off", "low", "medium", "high", "xhigh", "max"]
        )
        XCTAssertEqual(
            CoachEffort.allCases.map(\.label),
            ["None", "Low", "Medium", "High", "Extra high", "Max"]
        )
    }

    func testCatalogBuildsProviderGroupedOptions() {
        let selection = CoachModelSelection(
            modelPref: "cursor:composer-2.5",
            effort: .high,
            cursorStatus: .ready,
            cursorModels: [
                CursorCoachModel(
                    id: "composer-2.5",
                    displayName: "Composer 2.5",
                    description: "Fast"
                )
            ]
        )

        XCTAssertEqual(
            selection.options,
            [
                CoachModelOption(
                    id: "cursor:composer-2.5",
                    label: "Composer 2.5",
                    detail: "Fast",
                    provider: .cursor
                ),
            ]
        )
        XCTAssertEqual(selection.selectedOption.label, "Composer 2.5")
        XCTAssertEqual(selection.triggerLabel, "Composer 2.5")
    }

    func testSelectedCursorModelRemainsVisibleWhenCatalogIsUnavailable() {
        let selection = CoachModelSelection(
            modelPref: "cursor:previous-model",
            effort: .medium,
            cursorStatus: .unavailable,
            cursorModels: []
        )

        XCTAssertEqual(selection.options.count, 1)
        XCTAssertEqual(selection.selectedOption.id, "cursor:previous-model")
        XCTAssertEqual(selection.selectedOption.provider, .cursor)
    }

    @MainActor
    func testChatGPTCatalogUsesServerModelNamesAndSavesNamespacedPreference() async throws {
        let previousCache = CoachModelSelectionCache.latest
        defer { CoachModelSelectionCache.latest = previousCache }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CoachCatalogURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = APIClient(baseURL: URL(string: "https://coach-test.invalid")!, session: session)

        let store = CoachModelStore(cache: nil)
        await store.load(api: api)
        XCTAssertEqual(store.confirmedOption?.id, CoachModelOption.claude.id)
        XCTAssertTrue(store.selection.showsChatGPTSection)
        XCTAssertEqual(store.selection.health(.chatGPT), .ready)
        let option = try XCTUnwrap(store.selection.options.first(where: { $0.provider == .chatGPT }))
        XCTAssertEqual(option.id, "chatgpt:server-preview")
        XCTAssertEqual(option.label, "Server Preview")

        await store.selectModel(option, api: api)
        XCTAssertEqual(store.confirmedOption, option)
        XCTAssertEqual(store.selection.effort, .high)
        XCTAssertEqual(CoachModelWording.line(store.selection), "Server Preview")
        XCTAssertEqual(CoachModelWording.detail(store.selection), "Uses your ChatGPT plan")
        XCTAssertNil(store.selection.reasoningLabel)
    }

    func testMissingChatGPTRouteKeepsSavedPreferenceAndOtherCatalogs() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CoachCatalogURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let service = CoachModelSelectionService(api: APIClient(
            baseURL: URL(string: "https://older-coach-test.invalid")!, session: session
        ))

        let selection = try await service.load()
        XCTAssertNil(selection.chatGPTCatalog)
        XCTAssertEqual(selection.selectedOption.id, "chatgpt:saved-model")
        XCTAssertEqual(selection.triggerLabel, "saved-model")
        XCTAssertTrue(selection.supportedEfforts.isEmpty)
        XCTAssertEqual(selection.options.map(\.provider), [.anthropic, .cursor, .chatGPT])
        XCTAssertTrue(selection.showsChatGPTSection)
        XCTAssertEqual(selection.health(.chatGPT), .unavailable)
    }

    func testOnlyEligibleChatGPTStatusesShowNotices() throws {
        let statuses: [(String, CoachProviderHealth, Bool)] = [
            ("not_configured", .notConfigured, false),
            ("reauthorization_required", .reauthorizationRequired, true),
            ("unavailable", .unavailable, true)
        ]
        for (status, health, showsNotice) in statuses {
            let catalog = try JSONDecoder().decode(ChatGPTModelCatalogPayload.self, from: Data("""
            {"status":"\(status)","models":[]}
            """.utf8))
            var selection = CoachModelSelection.fallback
            selection.chatGPTCatalog = catalog
            XCTAssertEqual(catalog.status.notice != nil, showsNotice, status)
            XCTAssertEqual(selection.showsChatGPTSection, showsNotice, status)
            XCTAssertEqual(selection.health(.chatGPT), health, status)
            XCTAssertFalse(selection.options.contains(where: { $0.provider == .chatGPT }), status)
        }
    }

    @MainActor
    func testSigningOutClearsAnOwnersCachedSelectionAndDiscardsAnInFlightSave() async {
        let previous = CoachModelSelectionCache.latest
        defer { CoachModelSelectionCache.latest = previous }

        var selection = CoachModelSelection.fallback
        selection.modelPref = "chatgpt:saved-model"
        CoachModelSelectionCache.latest = selection
        let session = CoachModelSelectionCache.beginSave()
        CoachModelSelectionCache.clearSession()
        XCTAssertNil(CoachModelSelectionCache.latest)

        let nextSession = CoachModelSelectionCache.beginSave()
        CoachModelSelectionCache.endSave(session: nextSession, selection: .fallback)
        CoachModelSelectionCache.endSave(session: session, selection: selection)
        XCTAssertEqual(CoachModelSelectionCache.latest, .fallback)
    }

    func testUnknownPreferenceFallsBackToClaude() {
        let selection = CoachModelSelection(
            modelPref: "unsupported",
            effort: .low,
            cursorStatus: .notConfigured,
            cursorModels: []
        )

        XCTAssertEqual(selection.selectedOption, .claude)
        XCTAssertEqual(selection.triggerLabel, "Sonnet 5.5")
    }

    func testSelectedAnthropicModelKeepsItsIdentity() {
        let selection = CoachModelSelection(
            modelPref: "anthropic:claude-opus-4-6",
            effort: .xhigh,
            cursorStatus: .notConfigured,
            cursorModels: []
        )
        XCTAssertEqual(selection.selectedOption.id, "anthropic:claude-opus-4-6")
        XCTAssertEqual(selection.selectedOption.provider, .anthropic)
        XCTAssertEqual(selection.triggerLabel, "Opus 4.6")
    }

    func testSettingsPayloadDecodesExtraHighEffort() throws {
        let data = Data("""
        {"model_pref":"anthropic:claude-opus-4-6","coach_effort":"xhigh","cursor_available":false}
        """.utf8)
        let payload = try JSONDecoder().decode(CoachSettingsPayload.self, from: data)
        XCTAssertEqual(payload.modelPref, "anthropic:claude-opus-4-6")
        XCTAssertEqual(payload.coachEffort, .xhigh)
    }

    func testSettingsPayloadDecodesServerFieldNames() throws {
        let data = Data(
            """
            {
              "model_pref": "anthropic:claude-sonnet-5-5",
              "coach_effort": "max",
              "cursor_available": true
            }
            """.utf8
        )

        let payload = try JSONDecoder().decode(CoachSettingsPayload.self, from: data)

        XCTAssertEqual(payload.modelPref, CoachModelOption.claude.id)
        XCTAssertEqual(payload.coachEffort, .max)
        XCTAssertEqual(payload.cursorModelParams, [:])
        XCTAssertTrue(payload.cursorAvailable)
    }

    func testCatalogDecodesCursorReasoningParametersAndDefaults() throws {
        let data = Data(
            """
            {
              "status": "ready",
              "models": [{
                "id": "gpt-5.5",
                "display_name": "GPT-5.5",
                "description": null,
                "parameters": [{
                  "id": "effort",
                  "display_name": "Reasoning",
                  "values": [
                    {"value": "medium", "display_name": "Medium"},
                    {"value": "high", "display_name": "High"}
                  ]
                }],
                "variants": [{
                  "params": [{"id": "effort", "value": "medium"}],
                  "display_name": "Medium",
                  "description": null,
                  "is_default": true
                }]
              }]
            }
            """.utf8
        )

        let payload = try JSONDecoder().decode(
            CursorModelCatalogPayload.self,
            from: data
        )
        let model = try XCTUnwrap(payload.models.first)

        XCTAssertEqual(model.reasoningParameter?.id, "effort")
        XCTAssertEqual(
            model.defaultParameters,
            [CursorModelParameterSelection(id: "effort", value: "medium")]
        )
    }

    func testBooleanCursorReasoningUsesOnOffPresentation() {
        let parameter = CursorModelParameterDefinition(
            id: "thinking",
            displayName: "Reasoning",
            values: [
                CursorModelParameterValue(value: "true", displayName: nil),
                CursorModelParameterValue(value: "false", displayName: nil),
            ]
        )

        XCTAssertEqual(parameter.booleanValues?.on.value, "true")
        XCTAssertEqual(parameter.booleanValues?.off.value, "false")
        XCTAssertEqual(parameter.displayLabel(for: "true"), "Reasoning on")
        XCTAssertEqual(parameter.displayLabel(for: "false"), "Reasoning off")

        let selection = CoachModelSelection(
            modelPref: "cursor:claude-opus-5",
            effort: .high,
            cursorStatus: .ready,
            cursorModels: [
                CursorCoachModel(
                    id: "claude-opus-5",
                    displayName: "Opus 5",
                    description: nil,
                    parameters: [parameter],
                    variants: []
                )
            ],
            cursorModelParams: [
                "claude-opus-5": [
                    CursorModelParameterSelection(id: "thinking", value: "true")
                ]
            ]
        )
        XCTAssertEqual(selection.selectedCursorReasoningLabel, "Reasoning on")
    }
}

private final class CoachCatalogURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let olderServer = url.host == "older-coach-test.invalid"
        let statusCode: Int
        let body: String
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/settings"):
            let preference = olderServer ? "chatgpt:saved-model" : CoachModelOption.claude.id
            statusCode = 200
            body = settings(preference: preference)
        case ("POST", "/api/settings"):
            let preference = "chatgpt:server-preview"
            guard let data = requestBody,
                  (try? JSONDecoder().decode([String: String].self, from: data)) == ["model_pref": preference]
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotDecodeContentData))
                return
            }
            statusCode = 200
            body = settings(preference: preference)
        case ("GET", "/api/me/chatgpt-models"):
            statusCode = olderServer ? 404 : 200
            body = olderServer ? "" : #"{"status":"ready","models":[{"id":"server-preview","display_name":"Server Preview"}]}"#
        case ("GET", "/api/me/anthropic-models"):
            statusCode = 200
            body = #"{"status":"ready","models":[{"id":"fixture","display_name":"Anthropic Fixture","thinking":"none","efforts":[]}]}"#
        case ("GET", "/api/me/cursor-models"):
            statusCode = 200
            body = #"{"status":"ready","models":[{"id":"fixture","display_name":"Cursor Fixture"}]}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func settings(preference: String) -> String {
        #"{"model_pref":"\#(preference)","coach_effort":"high","cursor_available":true}"#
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
