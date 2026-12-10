import Foundation

enum CoachEffort: String, Codable, CaseIterable, Identifiable {
    case off
    case low
    case medium
    case high
    case xhigh
    case max

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Extra high"
        case .max: return "Max"
        }
    }

    var detail: String {
        switch self {
        case .off: return "No extended reasoning"
        case .low: return "Fastest"
        case .medium: return "Balanced"
        case .high: return "Thorough"
        case .xhigh: return "More thorough"
        case .max: return "Deepest"
        }
    }
}

enum CoachModelProvider: String, CaseIterable {
    case anthropic = "Anthropic"
    case cursor = "Cursor"
    case chatGPT = "ChatGPT"

    var preferencePrefix: String { "\(rawValue.lowercased()):" }
}

struct CoachModelOption: Identifiable, Equatable {
    let id: String
    let label: String
    let detail: String?
    let provider: CoachModelProvider

    /// Mirrors the server's default chat model (`FALLBACK_CHAT_MODEL` in
    /// apps/web/src/lib/coach/model-defaults.ts).
    static let claude = CoachModelOption(
        id: "anthropic:claude-sonnet-5-5",
        label: "Claude Sonnet 5.5",
        detail: "Balanced reasoning for thoughtful health coaching.",
        provider: .anthropic
    )
}

struct CoachSettingsPayload: Decodable {
    let modelPref: String
    let coachEffort: CoachEffort
    let cursorModelParams: [String: [CursorModelParameterSelection]]
    let cursorAvailable: Bool

    enum CodingKeys: String, CodingKey {
        case modelPref = "model_pref"
        case coachEffort = "coach_effort"
        case cursorModelParams = "cursor_model_params"
        case cursorAvailable = "cursor_available"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelPref = try container.decode(String.self, forKey: .modelPref)
        coachEffort = try container.decode(CoachEffort.self, forKey: .coachEffort)
        cursorModelParams = try container.decodeIfPresent(
            [String: [CursorModelParameterSelection]].self,
            forKey: .cursorModelParams
        ) ?? [:]
        cursorAvailable = try container.decode(Bool.self, forKey: .cursorAvailable)
    }
}

enum CursorModelCatalogStatus: String, Decodable {
    case ready
    case notConfigured = "not_configured"
    case invalidKey = "invalid_key"
    case unavailable

    var title: String {
        switch self {
        case .ready: return ""
        case .notConfigured: return "Connect Cursor for more models"
        case .invalidKey: return "Cursor key needs attention"
        case .unavailable: return "Cursor catalog is offline"
        }
    }

    var detail: String {
        switch self {
        case .ready: return ""
        case .notConfigured:
            return "Add a Cursor API key in Settings to unlock its model catalog."
        case .invalidKey:
            return "The configured key was rejected, so only Claude is available."
        case .unavailable:
            return "Claude is available while model discovery recovers."
        }
    }
}

struct CursorModelCatalogPayload: Decodable {
    let status: CursorModelCatalogStatus
    let models: [CursorCoachModel]
    /// Why the latest Cursor turn failed, when the user has to act on it.
    var recentFailure: ProviderTurnFailure? = nil

    enum CodingKeys: String, CodingKey {
        case status, models
        case recentFailure = "recent_failure"
    }
}

/// `recent_failure` on the model catalogs: the latest turn on a provider
/// failed for a reason the user must fix. The next successful turn clears it.
struct ProviderTurnFailure: Decodable, Equatable {
    enum Reason: String, Decodable {
        /// Plan or credits out of usage.
        case quota
        /// The provider rejected the key mid-conversation.
        case invalidKey = "invalid_key"
    }

    let reason: Reason
    let at: String
}

enum ChatGPTModelCatalogStatus: String, Decodable {
    case ready
    case notConfigured = "not_configured"
    case reauthorizationRequired = "reauthorization_required"
    case unavailable

    var notice: String? {
        switch self {
        case .ready, .notConfigured: return nil
        case .reauthorizationRequired: return CoachProviderHealth.reauthorizationRequired.detail(.chatGPT)
        case .unavailable: return CoachProviderHealth.unavailable.detail(.chatGPT)
        }
    }
}

struct ChatGPTModelCatalogPayload: Decodable, Equatable {
    let status: ChatGPTModelCatalogStatus
    let models: [ChatGPTCoachModel]
}

struct ChatGPTCoachModel: Decodable, Equatable {
    let id: String
    let displayName: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

struct CursorModelParameterSelection: Codable, Equatable {
    let id: String
    let value: String
}

struct CursorModelParameterValue: Decodable, Equatable, Identifiable {
    let value: String
    let displayName: String?

    var id: String { value }

    enum CodingKeys: String, CodingKey {
        case value
        case displayName = "display_name"
    }
}

struct CursorModelParameterDefinition: Decodable, Equatable {
    let id: String
    let displayName: String?
    let values: [CursorModelParameterValue]

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case values
    }

    var isReasoning: Bool {
        let normalizedID = id.lowercased()
        let normalizedName = (displayName ?? "").lowercased()
        return ["thinking", "reasoning", "effort", "thought_level"]
            .contains(normalizedID)
            || normalizedName.contains("thinking")
            || normalizedName.contains("reasoning")
            || normalizedName.contains("thought")
            || normalizedName.contains("effort")
    }

    var booleanValues: (on: CursorModelParameterValue, off: CursorModelParameterValue)? {
        guard values.count == 2 else { return nil }
        guard
            let on = values.first(where: { $0.value.lowercased() == "true" }),
            let off = values.first(where: { $0.value.lowercased() == "false" })
        else { return nil }
        return (on, off)
    }

    func displayLabel(for value: String) -> String {
        if let booleanValues {
            if value == booleanValues.on.value { return "Reasoning on" }
            if value == booleanValues.off.value { return "Reasoning off" }
        }
        return values.first(where: { $0.value == value })?.displayName ?? value
    }
}

struct CursorModelVariant: Decodable, Equatable {
    let params: [CursorModelParameterSelection]
    let displayName: String
    let description: String?
    let isDefault: Bool

    enum CodingKeys: String, CodingKey {
        case params
        case displayName = "display_name"
        case description
        case isDefault = "is_default"
    }
}

struct CursorCoachModel: Decodable, Identifiable, Equatable {
    let id: String
    let displayName: String
    let description: String?
    let parameters: [CursorModelParameterDefinition]
    let variants: [CursorModelVariant]

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case description
        case parameters
        case variants
    }

    init(
        id: String,
        displayName: String,
        description: String?,
        parameters: [CursorModelParameterDefinition] = [],
        variants: [CursorModelVariant] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.parameters = parameters
        self.variants = variants
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        parameters = try container.decodeIfPresent(
            [CursorModelParameterDefinition].self,
            forKey: .parameters
        ) ?? []
        variants = try container.decodeIfPresent(
            [CursorModelVariant].self,
            forKey: .variants
        ) ?? []
    }

    var reasoningParameter: CursorModelParameterDefinition? {
        parameters.first(where: { $0.isReasoning })
    }

    var defaultParameters: [CursorModelParameterSelection] {
        variants.first(where: { $0.isDefault })?.params ?? variants.first?.params ?? []
    }
}

struct CoachModelSelection: Equatable {
    var modelPref: String
    var effort: CoachEffort
    var cursorStatus: CursorModelCatalogStatus
    var cursorModels: [CursorCoachModel]
    var cursorModelParams: [String: [CursorModelParameterSelection]] = [:]
    var anthropicStatus: CursorModelCatalogStatus = .unavailable
    var anthropicModels: [AnthropicCoachModel] = []
    var anthropicFailure: ProviderTurnFailure? = nil
    var cursorFailure: ProviderTurnFailure? = nil
    var chatGPTCatalog: ChatGPTModelCatalogPayload?

    /// Shown once the server reported ChatGPT's state, including "not
    /// connected", so anyone can connect their own plan from the picker.
    var showsChatGPTSection: Bool {
        if modelPref.hasPrefix(CoachModelProvider.chatGPT.preferencePrefix) { return true }
        return chatGPTCatalog != nil
    }

    /// Whether `provider` can answer right now, and if not, why.
    func health(_ provider: CoachModelProvider) -> CoachProviderHealth {
        switch provider {
        case .anthropic: return CoachProviderHealth(catalog: anthropicStatus, failure: anthropicFailure)
        case .cursor: return CoachProviderHealth(catalog: cursorStatus, failure: cursorFailure)
        case .chatGPT:
            switch chatGPTCatalog?.status {
            case .ready: return .ready
            case .notConfigured: return .notConfigured
            case .reauthorizationRequired: return .reauthorizationRequired
            case .unavailable, nil: return .unavailable
            }
        }
    }

    /// The selected model's reasoning, as the picker and Settings say it
    /// ("High"), or nil when the model has no choice.
    var reasoningLabel: String? {
        selectedOption.provider == .anthropic
            ? (supportedEfforts.isEmpty ? nil : effectiveEffort.label)
            : selectedCursorReasoningLabel
    }

    static let fallback = CoachModelSelection(
        modelPref: CoachModelOption.claude.id,
        effort: .high,
        cursorStatus: .unavailable,
        cursorModels: []
    )

    var options: [CoachModelOption] {
        var result = anthropicModels.map {
            CoachModelOption(id: "anthropic:\($0.id)", label: $0.displayName,
                             // Said only when it is the exception; every other Claude reasons.
                             detail: $0.thinking == "none" ? "No extended reasoning" : nil,
                             provider: .anthropic)
        }
        // A catalog failure must not invent an available paid model. Keep only
        // the saved selection visible, with availability explained in the sheet.
        result.append(
            contentsOf: cursorModels.map {
                CoachModelOption(
                    id: "cursor:\($0.id)",
                    label: $0.displayName,
                    detail: $0.description,
                    provider: .cursor
                )
            }
        )

        if let chatGPTCatalog, chatGPTCatalog.status == .ready {
            result.append(contentsOf: chatGPTCatalog.models.map {
                CoachModelOption(
                    id: CoachModelProvider.chatGPT.preferencePrefix + $0.id,
                    label: $0.displayName,
                    detail: nil,
                    provider: .chatGPT
                )
            })
        }

        if !result.contains(where: { $0.id == modelPref }),
           let provider = CoachModelProvider.allCases.first(where: { modelPref.hasPrefix($0.preferencePrefix) }) {
            let rawID = String(modelPref.dropFirst(provider.preferencePrefix.count))
            result.append(
                CoachModelOption(
                    id: modelPref,
                    label: provider == .chatGPT ? rawID : Self.friendlyName(rawID),
                    detail: "Saved selection · \(rawID)",
                    provider: provider
                )
            )
        }
        return result
    }

    static func friendlyName(_ rawID: String) -> String {
        let parts = rawID.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude" else { return rawID }
        return "Claude " + parts[1].capitalized + " " + parts.dropFirst(2).joined(separator: ".")
    }

    var supportedEfforts: [CoachEffort] {
        let prefix = CoachModelProvider.anthropic.preferencePrefix
        guard modelPref.hasPrefix(prefix) else { return [] }
        let rawID = String(modelPref.dropFirst(prefix.count))
        return anthropicModels.first(where: { $0.id == rawID })?.efforts ?? []
    }

    /// The chosen model's context window: the catalog's figure when it has
    /// one, as the web's meter reads it.
    var contextWindow: Int {
        let prefix = CoachModelProvider.anthropic.preferencePrefix
        let catalog = modelPref.hasPrefix(prefix)
            ? anthropicModels.first(where: { $0.id == String(modelPref.dropFirst(prefix.count)) })?.maxInputTokens
            : nil
        return CoachContextWindow.window(modelPref: modelPref, catalogMaxInputTokens: catalog)
    }

    /// Mirrors effectiveAnthropicEffort on the server while preserving the
    /// stored preference for later model switches.
    var effectiveEffort: CoachEffort {
        if supportedEfforts.contains(effort) { return effort }
        return supportedEfforts.contains(.high) ? .high : supportedEfforts.first(where: { $0 != .off }) ?? .off
    }

    var selectedOption: CoachModelOption {
        options.first(where: { $0.id == modelPref }) ?? .claude
    }

    var triggerLabel: String {
        let option = selectedOption
        return option.provider == .chatGPT ? option.label : option.label.replacingOccurrences(of: "Claude ", with: "")
    }

    func cursorModel(for option: CoachModelOption) -> CursorCoachModel? {
        guard option.provider == .cursor else { return nil }
        let rawID = String(option.id.dropFirst("cursor:".count))
        return cursorModels.first(where: { $0.id == rawID })
    }

    func cursorParameters(
        for model: CursorCoachModel
    ) -> [CursorModelParameterSelection] {
        cursorModelParams[model.id] ?? model.defaultParameters
    }

    var selectedCursorReasoningLabel: String? {
        guard
            let model = cursorModel(for: selectedOption),
            let reasoning = model.reasoningParameter,
            let selected = cursorParameters(for: model).first(where: {
                $0.id == reasoning.id
            })
        else { return nil }
        return reasoning.displayLabel(for: selected.value)
    }
}

/// The part of the model choice the user sets: saved with POST /api/settings.
struct CoachModelPreference: Equatable {
    var modelPref: String
    var effort: CoachEffort
    var cursorModelParams: [String: [CursorModelParameterSelection]] = [:]

    static let fallback = CoachModelPreference(modelPref: CoachModelOption.claude.id, effort: .high)

    init(modelPref: String, effort: CoachEffort, cursorModelParams: [String: [CursorModelParameterSelection]] = [:]) {
        self.modelPref = modelPref
        self.effort = effort
        self.cursorModelParams = cursorModelParams
    }

    init(_ saved: CoachSettingsPayload) {
        self.init(modelPref: saved.modelPref, effort: saved.coachEffort, cursorModelParams: saved.cursorModelParams)
    }
}

/// `expected_model` on a chat send: the confirmed preference, as GET
/// /api/settings reported it, for the server to compare with what it saved.
struct CoachExpectedModel: Encodable, Equatable {
    let modelPref: String
    let coachEffort: CoachEffort
    /// The chosen Cursor model's saved parameters (`[]` if none); nil for a
    /// Claude model.
    let cursorParams: [CursorModelParameterSelection]?

    enum CodingKeys: String, CodingKey {
        case modelPref = "model_pref"
        case coachEffort = "coach_effort"
        case cursorParams = "cursor_params"
    }

    init(_ preference: CoachModelPreference) {
        modelPref = preference.modelPref
        coachEffort = preference.effort
        cursorParams = preference.modelPref.hasPrefix("cursor:")
            ? preference.cursorModelParams[String(preference.modelPref.dropFirst("cursor:".count))] ?? []
            : nil
    }
}

/// The part the providers report: their model catalogs and health. Only a
/// catalog fetch changes it; saving a preference never does.
struct CoachProviderCatalogs: Equatable {
    var cursorStatus: CursorModelCatalogStatus = .unavailable
    var cursorModels: [CursorCoachModel] = []
    var anthropicStatus: CursorModelCatalogStatus = .unavailable
    var anthropicModels: [AnthropicCoachModel] = []
    var anthropicFailure: ProviderTurnFailure?
    var cursorFailure: ProviderTurnFailure?
    var chatGPTCatalog: ChatGPTModelCatalogPayload?
}

extension CoachModelSelection {
    init(preference: CoachModelPreference, catalogs: CoachProviderCatalogs) {
        self.init(
            modelPref: preference.modelPref,
            effort: preference.effort,
            cursorStatus: catalogs.cursorStatus,
            cursorModels: catalogs.cursorModels,
            cursorModelParams: preference.cursorModelParams,
            anthropicStatus: catalogs.anthropicStatus,
            anthropicModels: catalogs.anthropicModels,
            anthropicFailure: catalogs.anthropicFailure,
            cursorFailure: catalogs.cursorFailure,
            chatGPTCatalog: catalogs.chatGPTCatalog
        )
    }

    var preference: CoachModelPreference {
        CoachModelPreference(modelPref: modelPref, effort: effort, cursorModelParams: cursorModelParams)
    }

    var catalogs: CoachProviderCatalogs {
        CoachProviderCatalogs(cursorStatus: cursorStatus, cursorModels: cursorModels,
                              anthropicStatus: anthropicStatus, anthropicModels: anthropicModels,
                              anthropicFailure: anthropicFailure, cursorFailure: cursorFailure,
                               chatGPTCatalog: chatGPTCatalog)
    }
}

/// One change to the preference, as sent to the server: only the field it
/// changes, so a save never writes back values it did not mean to change.
enum CoachPreferenceChange: Equatable {
    case model(String)
    case effort(CoachEffort)
    case cursorParameters(modelID: String, params: [CursorModelParameterSelection])

    func apply(to preference: inout CoachModelPreference) {
        switch self {
        case .model(let modelPref): preference.modelPref = modelPref
        case .effort(let effort): preference.effort = effort
        case .cursorParameters(let modelID, let params): preference.cursorModelParams[modelID] = params
        }
    }

    var failureMessage: String {
        switch self {
        case .model: return "Couldn’t switch models. Please try again."
        case .effort, .cursorParameters: return "Couldn’t change reasoning. Please try again."
        }
    }
}

struct CoachModelSelectionService {
    let api: APIClient

    /// The saved preference and the provider catalogs, fetched together.
    struct Loaded {
        let preference: CoachModelPreference
        let catalogs: CoachProviderCatalogs
        let chatGPTChecked: Bool
    }

    func load() async throws -> Loaded {
        async let settings: CoachSettingsPayload = api.get("/api/settings")
        async let cursor = loadCatalog()
        async let anthropic = loadAnthropicCatalog()
        async let chatGPT = loadChatGPTCatalog()
        let (loadedSettings, loadedCatalog, loadedAnthropic, loadedChatGPT) = try await (settings, cursor, anthropic, chatGPT)
        try Task.checkCancellation()
        let catalogs = CoachProviderCatalogs(
            cursorStatus: loadedCatalog.status,
            cursorModels: loadedCatalog.models,
            anthropicStatus: loadedAnthropic.status,
            anthropicModels: loadedAnthropic.models,
            anthropicFailure: loadedAnthropic.recentFailure,
            cursorFailure: loadedCatalog.recentFailure,
            chatGPTCatalog: loadedChatGPT.catalog
        )
        return Loaded(preference: CoachModelPreference(loadedSettings), catalogs: catalogs, chatGPTChecked: loadedChatGPT.checked)
    }

    func save(_ change: CoachPreferenceChange) async throws -> CoachSettingsPayload {
        switch change {
        case .model(let modelPref): return try await selectModel(modelPref)
        case .effort(let effort): return try await selectEffort(effort)
        case .cursorParameters(let modelID, let params):
            return try await selectCursorParameters(modelID: modelID, params: params)
        }
    }

    func selectModel(_ modelPref: String) async throws -> CoachSettingsPayload {
        try await api.post(
            "/api/settings",
            body: CoachSettingsUpdate(modelPref: modelPref, coachEffort: nil)
        )
    }

    func selectEffort(_ effort: CoachEffort) async throws -> CoachSettingsPayload {
        try await api.post(
            "/api/settings",
            body: CoachSettingsUpdate(modelPref: nil, coachEffort: effort)
        )
    }

    func selectCursorParameters(
        modelID: String,
        params: [CursorModelParameterSelection]
    ) async throws -> CoachSettingsPayload {
        try await api.post(
            "/api/settings",
            body: CoachSettingsUpdate(
                modelPref: nil,
                coachEffort: nil,
                cursorModelParams: CursorModelParamsUpdate(
                    modelID: modelID,
                    params: params
                )
            )
        )
    }

    private func loadAnthropicCatalog() async -> AnthropicModelCatalogPayload {
        do {
            return try await api.get("/api/me/anthropic-models")
        } catch {
            return AnthropicModelCatalogPayload(status: .unavailable, models: [])
        }
    }

    private func loadCatalog() async -> CursorModelCatalogPayload {
        do {
            return try await api.get("/api/me/cursor-models")
        } catch {
            return CursorModelCatalogPayload(status: .unavailable, models: [])
        }
    }

    private func loadChatGPTCatalog() async -> (catalog: ChatGPTModelCatalogPayload?, checked: Bool) {
        do {
            return (try await api.get("/api/me/chatgpt-models", quietStatuses: [404]), true)
        } catch APIError.serverError(404) {
            return (nil, true)
        } catch {
            return (nil, false)
        }
    }
}

private struct CoachSettingsUpdate: Encodable {
    let modelPref: String?
    let coachEffort: CoachEffort?
    let cursorModelParams: CursorModelParamsUpdate?

    enum CodingKeys: String, CodingKey {
        case modelPref = "model_pref"
        case coachEffort = "coach_effort"
        case cursorModelParams = "cursor_model_params"
    }

    init(
        modelPref: String?,
        coachEffort: CoachEffort?,
        cursorModelParams: CursorModelParamsUpdate? = nil
    ) {
        self.modelPref = modelPref
        self.coachEffort = coachEffort
        self.cursorModelParams = cursorModelParams
    }
}

private struct CursorModelParamsUpdate: Encodable {
    let modelID: String
    let params: [CursorModelParameterSelection]

    enum CodingKeys: String, CodingKey {
        case modelID = "model_id"
        case params
    }
}

struct AnthropicModelCatalogPayload: Decodable {
    let status: CursorModelCatalogStatus
    let models: [AnthropicCoachModel]
    var recentFailure: ProviderTurnFailure? = nil

    enum CodingKeys: String, CodingKey {
        case status, models
        case recentFailure = "recent_failure"
    }
}

struct AnthropicCoachModel: Decodable, Identifiable, Equatable {
    let id: String
    let displayName: String
    let thinking: String
    let efforts: [CoachEffort]
    /// The model's context window from Anthropic's Models API; nil when the
    /// catalog doesn't say.
    var maxInputTokens: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, thinking, efforts
        case displayName = "display_name"
        case maxInputTokens = "max_input_tokens"
    }
}

/// Whether a provider can answer right now, from its model catalog and the
/// latest turn that used it. Settings and the model picker both say it.
enum CoachProviderHealth: Equatable {
    case ready
    /// The plan or credits ran out on the latest turn.
    case outOfUsage
    /// The provider rejected the key (catalog check or the latest turn).
    case keyRejected
    case reauthorizationRequired
    case notConfigured
    /// The catalog couldn't be reached; the key may still be fine.
    case unavailable

    init(catalog: CursorModelCatalogStatus, failure: ProviderTurnFailure?) {
        switch (catalog, failure?.reason) {
        case (.invalidKey, _), (.ready, .invalidKey?): self = .keyRejected
        case (.notConfigured, _): self = .notConfigured
        // Usage is known only from a turn; the catalog still lists models.
        case (_, .quota?): self = .outOfUsage
        case (.unavailable, _): self = .unavailable
        case (.ready, _): self = .ready
        }
    }

    var isWorking: Bool { self == .ready }

    /// Two or three words for a trailing value: "Working", "Key rejected".
    var title: String {
        switch self {
        case .ready: return "Working"
        case .outOfUsage: return "Out of usage"
        case .keyRejected: return "Key rejected"
        case .reauthorizationRequired: return "Reconnect"
        case .notConfigured: return "Not set up"
        case .unavailable: return "Can’t reach"
        }
    }

    /// One sentence on what it means and what fixes it.
    func detail(_ provider: CoachModelProvider) -> String {
        let name = provider.rawValue
        switch self {
        case .ready:
            return provider == .chatGPT ? "Uses your ChatGPT plan" : "\(name) models are available."
        case .outOfUsage:
            return provider == .cursor
                ? "Your Cursor plan is out of usage. Pick another model, or add a key with usage left."
                : "Anthropic credits ran out. Top up the account, or add another key."
        case .keyRejected:
            return "\(name) rejected the key. Update it to use \(name) models."
        case .reauthorizationRequired:
            return "Reconnect \(name) in Settings to use your plan in Coach."
        case .notConfigured:
            return provider == .chatGPT
                ? "ChatGPT isn’t connected."
                : "Add a \(name) API key to use its models."
        case .unavailable:
            return provider == .chatGPT
                ? "ChatGPT models are temporarily unavailable."
                : "Couldn’t reach \(name) to list models. Your key may still work."
        }
    }

    /// Whether the fix is in the provider's key page.
    /// The fix for ChatGPT, which uses a sign-in rather than a key.
    var chatGPTActionLabel: String? {
        switch self {
        case .notConfigured: return "Connect ChatGPT"
        case .reauthorizationRequired, .keyRejected: return "Reconnect ChatGPT"
        case .ready, .unavailable, .outOfUsage: return nil
        }
    }

    var keyActionLabel: String? {
        switch self {
        case .keyRejected: return "Update key"
        case .notConfigured: return "Add key"
        case .outOfUsage: return "Change key"
        case .ready, .unavailable, .reauthorizationRequired: return nil
        }
    }

    /// SF Symbol for the state.
    var symbol: String {
        switch self {
        case .ready: return "checkmark.circle.fill"
        case .outOfUsage, .keyRejected, .reauthorizationRequired: return "exclamationmark.triangle.fill"
        case .notConfigured: return "key"
        case .unavailable: return "wifi.exclamationmark"
        }
    }
}
