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
}

enum ChatGPTModelCatalogStatus: String, Decodable {
    case ready
    case notConfigured = "not_configured"
    case reauthorizationRequired = "reauthorization_required"
    case unavailable

    var notice: String? {
        switch self {
        case .ready, .notConfigured: return nil
        case .reauthorizationRequired: return "Reconnect ChatGPT on your Mac to use your plan in Coach."
        case .unavailable: return "ChatGPT models are temporarily unavailable."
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
    var chatGPTCatalog: ChatGPTModelCatalogPayload?

    static let fallback = CoachModelSelection(
        modelPref: CoachModelOption.claude.id,
        effort: .high,
        cursorStatus: .unavailable,
        cursorModels: []
    )

    var options: [CoachModelOption] {
        var result = anthropicModels.map {
            CoachModelOption(id: "anthropic:\($0.id)", label: $0.displayName,
                             detail: $0.thinking == "none" ? "Standard replies" : "Supports extended reasoning",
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

/// The last selection loaded from or saved to the server. Every conversation
/// creates its own selection, so without this each new one would show the
/// built-in fallback model until its own settings request returned.
@MainActor
enum CoachModelSelectionCache {
    /// Only server-confirmed values: set after a load or a successful save,
    /// never from an optimistic edit.
    static var latest: CoachModelSelection?
    /// Bumped when any save starts and again when it settles, so a load that
    /// began before or during a save discards its result instead of
    /// overwriting the newer choice.
    private(set) static var revision = 0
    private static var session = 0

    static func beginSave() -> Int {
        revision += 1
        return session
    }

    static func endSave(session: Int, selection: CoachModelSelection?) {
        guard session == self.session else { return }
        if let selection { latest = selection }
        revision += 1
    }

    static func clearSession() {
        latest = nil
        revision += 1
        session += 1
    }
}

/// The selection displayed by one conversation and used when it captures a send.
struct CoachChatModel {
    var selection: CoachModelSelection
    var isSaving = false
    private(set) var hasLoadedSettings: Bool
    var needsRefresh = false

    init(confirmed: CoachModelSelection?) {
        selection = confirmed ?? .fallback
        hasLoadedSettings = confirmed != nil
    }

    var confirmedOption: CoachModelOption? {
        guard hasLoadedSettings, !isSaving, !needsRefresh else { return nil }
        let option = selection.selectedOption
        return option.id == selection.modelPref ? option : nil
    }

    mutating func applyLoadedSettings(_ loaded: CoachModelSelection) {
        selection = loaded
        hasLoadedSettings = true
        needsRefresh = false
    }
}

struct CoachModelSelectionService {
    let api: APIClient

    func load() async throws -> CoachModelSelection {
        async let settings: CoachSettingsPayload = api.get("/api/settings")
        async let cursor = loadCatalog()
        async let anthropic = loadAnthropicCatalog()
        async let chatGPT = loadChatGPTCatalog()
        let (loadedSettings, loadedCatalog, loadedAnthropic, loadedChatGPT) = try await (settings, cursor, anthropic, chatGPT)
        try Task.checkCancellation()
        return CoachModelSelection(
            modelPref: loadedSettings.modelPref,
            effort: loadedSettings.coachEffort,
            cursorStatus: loadedCatalog.status,
            cursorModels: loadedCatalog.models,
            cursorModelParams: loadedSettings.cursorModelParams,
            anthropicStatus: loadedAnthropic.status,
            anthropicModels: loadedAnthropic.models,
            chatGPTCatalog: loadedChatGPT
        )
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

    func loadChatGPTCatalog() async -> ChatGPTModelCatalogPayload? {
        // An older server has no catalog route. A transport failure also tells
        // us nothing about whether the signed-in account can use ChatGPT.
        try? await api.get("/api/me/chatgpt-models", quietStatuses: [404])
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
}

struct AnthropicCoachModel: Decodable, Identifiable, Equatable {
    let id: String
    let displayName: String
    let thinking: String
    let efforts: [CoachEffort]

    enum CodingKeys: String, CodingKey {
        case id, thinking, efforts
        case displayName = "display_name"
    }
}
