import Foundation
import Observation

/// The Coach model and reasoning choice, loaded from and saved to the server.
/// One per presenter (the chat's model line, the Settings row); every one
/// shares `CoachModelSelectionCache`, so a new one starts on the last saved
/// choice and a load that raced a save never overwrites it.
@MainActor
@Observable
final class CoachModelStore {
    private(set) var selection: CoachModelSelection
    private(set) var isLoading = true
    /// False until settings loaded once in this app session.
    private(set) var hasLoadedSettings: Bool
    private(set) var isSaving = false
    private(set) var needsRefresh = false
    private(set) var errorMessage: String?
    @ObservationIgnored private var loadGeneration = 0

    convenience init() {
        self.init(cache: CoachModelSelectionCache.latest)
    }

    init(cache: CoachModelSelection?) {
        selection = cache ?? .fallback
        hasLoadedSettings = cache != nil
    }

    /// Nothing loaded yet in this app session: show a placeholder rather than
    /// a model name that may not be the saved one.
    var showsPlaceholder: Bool { !hasLoadedSettings && isLoading }

    /// Whether a choice can be made now.
    var canChoose: Bool { hasLoadedSettings && !isLoading && !isSaving && !needsRefresh }

    /// The server-confirmed model this presenter is showing to the user.
    var confirmedOption: CoachModelOption? {
        guard hasLoadedSettings, !isSaving, !needsRefresh else { return nil }
        let option = selection.selectedOption
        return option.id == selection.modelPref ? option : nil
    }

    func requireRefresh() { needsRefresh = true }

    func load(api: APIClient) async {
        guard !isSaving else { return }
        loadGeneration &+= 1
        let generation = loadGeneration
        let refreshing = needsRefresh
        isLoading = true
        errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }
        let revision = CoachModelSelectionCache.revision
        do {
            let loaded = try await CoachModelSelectionService(api: api).load()
            // Keep a newer load, save, or model conflict.
            guard generation == loadGeneration, revision == CoachModelSelectionCache.revision,
                  refreshing == needsRefresh, !isSaving else { return }
            selection = loaded
            CoachModelSelectionCache.latest = loaded
            hasLoadedSettings = true
            needsRefresh = false
        } catch is CancellationError {
            return
        } catch {
            guard !APIError.isCancellation(error), generation == loadGeneration,
                  revision == CoachModelSelectionCache.revision, refreshing == needsRefresh else { return }
            // Settings already loaded in this session stay usable; only a
            // picker with nothing loaded is blocked until a retry succeeds.
            errorMessage = hasLoadedSettings && !needsRefresh
                ? "Couldn’t refresh your Coach settings. Showing the last saved choice."
                : "Couldn’t load your saved Coach settings."
        }
    }

    func refreshForPresentation(api: APIClient) async {
        if needsRefresh || (!hasLoadedSettings && !isLoading) {
            await load(api: api)
            return
        }
        // ChatGPT may have been connected or reauthorized on the Mac.
        guard !isLoading, !isSaving else { return }
        let generation = loadGeneration
        let revision = CoachModelSelectionCache.revision
        guard let catalog = await CoachModelSelectionService(api: api).loadChatGPTCatalog(),
              !Task.isCancelled, generation == loadGeneration, !needsRefresh,
              revision == CoachModelSelectionCache.revision else { return }
        selection.chatGPTCatalog = catalog
    }

    func selectModel(_ option: CoachModelOption, api: APIClient) async {
        guard canChoose, option.id != selection.modelPref else { return }
        let previous = selection.modelPref
        selection.modelPref = option.id
        await save(failure: "Couldn’t switch models. Please try again.", revert: { $0.modelPref = previous }) {
            try await CoachModelSelectionService(api: api).selectModel(option.id)
        }
    }

    func selectEffort(_ effort: CoachEffort, api: APIClient) async {
        guard canChoose, selection.supportedEfforts.contains(effort), effort != selection.effort else { return }
        let previous = selection.effort
        selection.effort = effort
        await save(failure: "Couldn’t change reasoning. Please try again.", revert: { $0.effort = previous }) {
            try await CoachModelSelectionService(api: api).selectEffort(effort)
        }
    }

    func selectCursorValue(_ value: String, model: CursorCoachModel, parameter: CursorModelParameterDefinition,
                           api: APIClient) async {
        let current = selection.cursorParameters(for: model).first { $0.id == parameter.id }?.value
        guard canChoose, value != current else { return }
        let previous = selection.cursorModelParams
        let next = selection.cursorParameters(for: model).filter { $0.id != parameter.id }
            + [CursorModelParameterSelection(id: parameter.id, value: value)]
        selection.cursorModelParams[model.id] = next
        await save(failure: "Couldn’t change reasoning. Please try again.",
                   revert: { $0.cursorModelParams = previous }) {
            try await CoachModelSelectionService(api: api).selectCursorParameters(modelID: model.id, params: next)
        }
    }

    /// Applies an optimistic edit's save: the server's answer on success, the
    /// previous value on failure. Bumps the cache revision around it so a load
    /// that began before or during the save drops its result.
    private func save(failure: String, revert: (inout CoachModelSelection) -> Void,
                      _ request: () async throws -> CoachSettingsPayload) async {
        isSaving = true
        let session = CoachModelSelectionCache.beginSave()
        var confirmedSelection: CoachModelSelection?
        errorMessage = nil
        defer {
            isSaving = false
            CoachModelSelectionCache.endSave(session: session, selection: confirmedSelection)
        }
        do {
            let saved = try await request()
            selection.modelPref = saved.modelPref
            selection.effort = saved.coachEffort
            selection.cursorModelParams = saved.cursorModelParams
            confirmedSelection = selection
        } catch is CancellationError {
            revert(&selection)
        } catch {
            revert(&selection)
            if !APIError.isCancellation(error) { errorMessage = failure }
        }
    }
}

/// How a model choice is said in one line.
enum CoachModelWording {
    /// "Gemini 4 Neon, high reasoning" for the chat's model line.
    static func line(_ selection: CoachModelSelection) -> String {
        guard let reasoning = phrase(selection) else { return selection.triggerLabel }
        return "\(selection.triggerLabel), \(reasoning.lowercased())"
    }

    /// "High reasoning, Cursor" under the model's name.
    static func detail(_ selection: CoachModelSelection) -> String {
        if selection.selectedOption.provider == .chatGPT {
            return CoachProviderHealth.ready.detail(.chatGPT)
        }
        let provider = selection.selectedOption.provider.rawValue
        guard let reasoning = phrase(selection) else { return provider }
        return "\(reasoning), \(provider)"
    }

    /// "High reasoning"; a Cursor on/off value already says "Reasoning on".
    static func phrase(_ selection: CoachModelSelection) -> String? {
        guard let label = selection.reasoningLabel else { return nil }
        return label.lowercased().hasPrefix("reasoning") ? label : "\(label) reasoning"
    }
}
