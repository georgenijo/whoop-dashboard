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
    var errorMessage: String?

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
    var canChoose: Bool { hasLoadedSettings && !isLoading && !isSaving }

    func load(api: APIClient) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let revision = CoachModelSelectionCache.revision
        do {
            let loaded = try await CoachModelSelectionService(api: api).load()
            // A save that started after this load began is newer; keep it.
            guard revision == CoachModelSelectionCache.revision, !isSaving else { return }
            selection = loaded
            CoachModelSelectionCache.latest = loaded
            hasLoadedSettings = true
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            if APIError.isCancellation(error) { return }
            // Settings already loaded in this session stay usable; only a
            // picker with nothing loaded is blocked until a retry succeeds.
            errorMessage = hasLoadedSettings
                ? "Couldn’t refresh your Coach settings. Showing the last saved choice."
                : "Couldn’t load your saved Coach settings."
        }
    }

    func selectModel(_ option: CoachModelOption, api: APIClient) async {
        guard !isSaving, option.id != selection.modelPref else { return }
        let previous = selection.modelPref
        selection.modelPref = option.id
        await save(failure: "Couldn’t switch models. Please try again.", revert: { $0.modelPref = previous }) {
            try await CoachModelSelectionService(api: api).selectModel(option.id)
        }
    }

    func selectEffort(_ effort: CoachEffort, api: APIClient) async {
        guard selection.supportedEfforts.contains(effort), effort != selection.effort, !isSaving else { return }
        let previous = selection.effort
        selection.effort = effort
        await save(failure: "Couldn’t change reasoning. Please try again.", revert: { $0.effort = previous }) {
            try await CoachModelSelectionService(api: api).selectEffort(effort)
        }
    }

    func selectCursorValue(_ value: String, model: CursorCoachModel, parameter: CursorModelParameterDefinition,
                           api: APIClient) async {
        let current = selection.cursorParameters(for: model).first { $0.id == parameter.id }?.value
        guard value != current, !isSaving else { return }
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
        CoachModelSelectionCache.beginSave()
        errorMessage = nil
        defer {
            isSaving = false
            CoachModelSelectionCache.endSave()
        }
        do {
            let saved = try await request()
            selection.modelPref = saved.modelPref
            selection.effort = saved.coachEffort
            selection.cursorModelParams = saved.cursorModelParams
            CoachModelSelectionCache.latest = selection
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
