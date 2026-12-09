import Foundation
import Observation

/// The Coach model and reasoning choice, loaded from and saved to the server.
///
/// One for the app (`shared`): the chat's model line, its sheet and Settings
/// all read the same instance, so a choice made in one is what the others
/// show, with nothing to keep in sync.
///
/// - The preference (model, reasoning, Cursor values) and the provider
///   catalogs (models, health) are kept apart. A save changes only the
///   preference; only a catalog fetch changes health or its freshness.
/// - Saves run one at a time, in the order they were made. Each sends only
///   its own change; the shown preference is the last server-confirmed one
///   with the changes still waiting applied on top, so a failed save falls
///   back to what the server holds.
/// - Every fetch is numbered, and an older answer never overwrites a newer
///   one. A fetch's preference is dropped when a save started or settled
///   while it ran.
@MainActor
@Observable
final class CoachModelStore {
    static let shared = CoachModelStore()

    /// The preference the server last confirmed, by a load or a settled
    /// save; nil until one loads.
    private(set) var confirmed: CoachModelPreference?
    /// Changes saving or waiting to save, oldest first.
    private var pending: [(seq: Int, change: CoachPreferenceChange)] = []
    private(set) var catalogs: CoachProviderCatalogs
    /// When the catalogs and provider health were last fetched.
    private(set) var catalogsCheckedAt: Date?
    private(set) var chatGPTCheckedAt: Date?
    var errorMessage: String?

    private var blockingLoads = 0
    private var firstLoadFailed = false

    /// Changes are numbered as they are made; `confirmedSeq` is the newest
    /// one whose server answer became `confirmed`.
    private var mutationSeq = 0
    private var confirmedSeq = 0
    /// The newest change whose save failed (and was rolled back).
    private var lastFailedSeq = 0
    /// Senders waiting for saves to settle; woken when none is left, when
    /// their task is cancelled, or when their time runs out.
    private var settleWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// Bumped when a save starts and when it settles: a fetch that saw
    /// another value began before a change the server may not have shown it.
    private var preferenceEpoch = 0
    private var saveQueue: Task<Void, Never>?

    private var fetchSeq = 0
    private var appliedFetchSeq = 0
    private var inFlight: (seq: Int, task: Task<Void, Never>)?
    /// Health must come from a fetch numbered at least this: set when a
    /// reply ends, so a fetch that started before then doesn't count.
    private var healthNeededFrom = 0
    /// Bumped by `reset` (sign-out): nothing started before lands after.
    private(set) var account = 0
    private var preferenceNeededFrom: Int?
    private var chatGPTNeededFrom = 0

    convenience init() {
        self.init(cache: nil)
    }

    /// Starts on `cache` as if the server had confirmed it (previews, tests).
    init(cache: CoachModelSelection?) {
        confirmed = cache?.preference
        catalogs = cache?.catalogs ?? CoachProviderCatalogs()
    }

    /// What every presenter shows: the confirmed preference with the changes
    /// still saving applied, over the latest catalogs.
    var selection: CoachModelSelection {
        var preference = confirmed ?? .fallback
        for item in pending { item.change.apply(to: &preference) }
        return CoachModelSelection(preference: preference, catalogs: catalogs)
    }

    /// False until settings loaded once in this app session.
    var hasLoadedSettings: Bool { confirmed != nil }

    var isSaving: Bool { !pending.isEmpty }

    /// A first load, or an explicit re-check ("Check providers again"). A
    /// refresh of a list already on screen runs quietly and never blocks.
    var isLoading: Bool { blockingLoads > 0 || (confirmed == nil && !firstLoadFailed) }

    /// Nothing loaded yet in this app session: show a placeholder rather than
    /// a model name that may not be the saved one.
    var showsPlaceholder: Bool { !hasLoadedSettings && isLoading }

    /// Whether a choice can be made now. A save in progress doesn't block
    /// another: it waits its turn.
    var canChoose: Bool { hasLoadedSettings && !isLoading && !needsRefresh }

    var needsRefresh: Bool { preferenceNeededFrom != nil }

    /// The named model shown by the picker, including an optimistic save.
    var visibleOption: CoachModelOption? {
        guard hasLoadedSettings, !needsRefresh else { return nil }
        let shown = selection
        return shown.selectedOption.id == shown.modelPref ? shown.selectedOption : nil
    }

    var confirmedOption: CoachModelOption? {
        isSaving ? nil : visibleOption
    }

    func canSelectModel(_ option: CoachModelOption) -> Bool {
        guard canChoose else { return false }
        guard option.provider == .chatGPT else { return true }
        return catalogs.chatGPTCatalog?.status == .ready
            && catalogs.chatGPTCatalog?.models.contains {
                CoachModelProvider.chatGPT.preferencePrefix + $0.id == option.id
            } == true
    }

    func requireRefresh() {
        preferenceNeededFrom = fetchSeq + 1
    }

    func markChatGPTReconnect(account startAccount: Int) {
        guard startAccount == account else { return }
        chatGPTNeededFrom = fetchSeq + 1
        chatGPTCheckedAt = nil
        catalogs.chatGPTCatalog = ChatGPTModelCatalogPayload(status: .reauthorizationRequired, models: [])
    }

    // MARK: Loading

    /// Fetches the preference and catalogs, or reuses catalogs fetched less
    /// than `maxAge` seconds ago. Joins a fetch already running unless
    /// `force` asks for one that starts now (after a key change, on a retry).
    func load(api: APIClient, maxAge: TimeInterval = 0, force: Bool = false) async {
        // Everything here belongs to the account it started on: after a
        // sign-out it neither unblocks nor blocks the next account's picker.
        let startAccount = account
        let blocking = confirmed == nil || force
        if blocking { blockingLoads += 1 }
        defer { if blocking, startAccount == account { blockingLoads -= 1 } }
        if force { firstLoadFailed = false }
        if force { errorMessage = nil }
        let needed = force ? fetchSeq + 1 : max(healthNeededFrom, preferenceNeededFrom ?? 0, chatGPTNeededFrom)
        while startAccount == account {
            if !force, confirmed != nil, appliedFetchSeq >= needed, let checked = catalogsCheckedAt,
               Date().timeIntervalSince(checked) < maxAge,
               let chatGPTCheckedAt, Date().timeIntervalSince(chatGPTCheckedAt) < maxAge {
                return
            }
            if let running = inFlight, running.seq >= needed {
                await running.task.value
                return
            }
            if let running = inFlight, !force {
                // Started before the answer it must give could exist: let it
                // land, then ask again (one follow-up, shared by everyone
                // who was waiting).
                await running.task.value
                continue  // re-checked against the account first
            }
            await startFetch(api: api).value
            return
        }
    }

    /// A reply ended, so a provider may have just run out or recovered: the
    /// next fetch must start after now. Quiet; never blocks a choice.
    func turnEnded(api: APIClient) async {
        healthNeededFrom = fetchSeq + 1
        await load(api: api, maxAge: 0)
    }

    private func startFetch(api: APIClient) -> Task<Void, Never> {
        fetchSeq += 1
        let seq = fetchSeq
        let epoch = preferenceEpoch
        let startAccount = account
        let task = Task { @MainActor [weak self] in
            do {
                let loaded = try await CoachModelSelectionService(api: api).load()
                self?.land(seq: seq, epoch: epoch, account: startAccount, loaded: loaded)
            } catch {
                self?.fail(seq: seq, account: startAccount, error: error)
            }
        }
        inFlight = (seq, task)
        return task
    }

    private func land(seq: Int, epoch: Int, account startAccount: Int,
                      loaded: CoachModelSelectionService.Loaded) {
        if inFlight?.seq == seq { inFlight = nil }
        // Signed out since, or a newer fetch already answered.
        guard startAccount == account, seq > appliedFetchSeq else { return }
        appliedFetchSeq = seq
        var updated = loaded.catalogs
        let now = Date()
        if seq >= chatGPTNeededFrom, loaded.chatGPTChecked {
            chatGPTCheckedAt = now
        } else {
            updated.chatGPTCatalog = catalogs.chatGPTCatalog
            if seq >= chatGPTNeededFrom { chatGPTCheckedAt = nil }
        }
        if catalogs != updated { catalogs = updated }
        catalogsCheckedAt = now
        // A save that started or settled while this ran is newer than the
        // preference it read.
        if epoch == preferenceEpoch, pending.isEmpty {
            if confirmed != loaded.preference { confirmed = loaded.preference }
            if let needed = preferenceNeededFrom, seq >= needed { preferenceNeededFrom = nil }
        }
        firstLoadFailed = false
        errorMessage = nil
    }

    private func fail(seq: Int, account startAccount: Int, error: Error) {
        if inFlight?.seq == seq { inFlight = nil }
        guard startAccount == account, seq > appliedFetchSeq,
              !(error is CancellationError), !APIError.isCancellation(error) else { return }
        if confirmed == nil { firstLoadFailed = true }
        // Settings already loaded in this session stay usable; only a
        // picker with nothing loaded is blocked until a retry succeeds.
        errorMessage = confirmed != nil
            ? "Couldn’t refresh your Coach settings. Showing the last saved choice."
            : "Couldn’t load your saved Coach settings."
    }

    /// Sign-out: the next account must not see this one's choice.
    func reset() {
        account += 1
        // The old account's fetch can't land (its account no longer
        // matches); stop it, and forget the loads waiting on it.
        inFlight?.task.cancel()
        inFlight = nil
        blockingLoads = 0
        lastFailedSeq = 0
        wakeAllWaiters()
        saveQueue = nil
        pending = []
        confirmed = nil
        confirmedSeq = 0
        catalogs = CoachProviderCatalogs()
        catalogsCheckedAt = nil
        chatGPTCheckedAt = nil
        preferenceNeededFrom = nil
        chatGPTNeededFrom = 0
        appliedFetchSeq = 0
        healthNeededFrom = 0
        firstLoadFailed = false
        errorMessage = nil
    }

    // MARK: Saving

    enum SettleOutcome: Equatable {
        /// Every change that was waiting, and any made meanwhile, saved.
        case saved
        /// One failed and was rolled back, or the account changed.
        case failed
        /// The waiting task was cancelled (Stop, or the view went away). The
        /// saves carry on; only the wait ends.
        case cancelled
        /// Still saving after `timeout` seconds.
        case timedOut
    }

    /// Waits until no model change is saving, so a message sent now uses the
    /// model on screen (the server reads the saved one). Ends at once when
    /// the calling task is cancelled, without touching the saves.
    func settled(timeout: TimeInterval = 30) async -> SettleOutcome {
        guard let first = pending.first?.seq else { return .saved }
        let startAccount = account
        let id = UUID()
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self?.wake(id) }
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled || !isSaving {
                    continuation.resume()
                } else {
                    settleWaiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.wake(id) }
        }
        timer.cancel()
        if Task.isCancelled { return .cancelled }
        guard startAccount == account else { return .failed }
        if isSaving { return .timedOut }
        return lastFailedSeq < first ? .saved : .failed
    }

    private func wake(_ id: UUID) {
        settleWaiters.removeValue(forKey: id)?.resume()
    }

    private func wakeAllWaiters() {
        let waiters = settleWaiters.values
        settleWaiters = [:]
        waiters.forEach { $0.resume() }
    }

    func selectModel(_ option: CoachModelOption, api: APIClient) async {
        guard canSelectModel(option), option.id != selection.modelPref else { return }
        await save(.model(option.id), api: api)
    }

    func selectEffort(_ effort: CoachEffort, api: APIClient) async {
        let current = selection
        guard current.supportedEfforts.contains(effort), effort != current.effort else { return }
        await save(.effort(effort), api: api)
    }

    func selectCursorValue(_ value: String, model: CursorCoachModel, parameter: CursorModelParameterDefinition,
                           api: APIClient) async {
        let params = selection.cursorParameters(for: model)
        guard value != params.first(where: { $0.id == parameter.id })?.value else { return }
        let next = params.filter { $0.id != parameter.id } + [CursorModelParameterSelection(id: parameter.id, value: value)]
        await save(.cursorParameters(modelID: model.id, params: next), api: api)
    }

    /// Shows `change` at once and queues its save behind any still running.
    /// Returns once it settled.
    private func save(_ change: CoachPreferenceChange, api: APIClient) async {
        guard confirmed != nil else { return }
        mutationSeq += 1
        let seq = mutationSeq
        let startAccount = account
        pending.append((seq, change))
        preferenceEpoch += 1
        errorMessage = nil
        let previous = saveQueue
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await self?.send(seq: seq, change: change, account: startAccount, api: api)
        }
        saveQueue = task
        await task.value
    }

    private func send(seq: Int, change: CoachPreferenceChange, account startAccount: Int, api: APIClient) async {
        guard startAccount == account else { return }
        let outcome: Result<CoachSettingsPayload, Error>
        do {
            outcome = .success(try await CoachModelSelectionService(api: api).save(change))
        } catch {
            outcome = .failure(error)
        }
        guard startAccount == account else { return }
        pending.removeAll { $0.seq == seq }
        preferenceEpoch += 1
        defer { if pending.isEmpty { wakeAllWaiters() } }
        switch outcome {
        case .success(let saved):
            // Saves settle in order, so this is the newest; the check keeps
            // it that way if that ever changes.
            if seq > confirmedSeq {
                confirmedSeq = seq
                confirmed = CoachModelPreference(saved)
            }
        case .failure(let error):
            // `confirmed` is still the server's; the shown preference falls
            // back to it (plus any later changes still waiting).
            lastFailedSeq = max(lastFailedSeq, seq)
            if !(error is CancellationError), !APIError.isCancellation(error) {
                errorMessage = change.failureMessage
            }
        }
    }
}

/// A chat message goes only on the model the person sees.
enum ChatSendGate {
    static let modelNotSaved =
        "Your model change didn’t save, so this wasn’t sent. Your message is kept: choose the model again, or send it as it is."
    static let modelChangedWhileSending =
        "Your model changed while sending; check it and send again."
    /// How long a message waits for a model change to save.
    static let timeout: TimeInterval = 30

    enum Outcome: Equatable {
        /// Send now, telling the server this model (nil before settings
        /// ever loaded: the server checks nothing).
        case ready(CoachExpectedModel?)
        case failed
        case cancelled
        case timedOut
    }

    /// Waits for any model change still saving, then names the model the
    /// screen shows, which is now the one the server saved.
    @MainActor
    static func wait(_ store: CoachModelStore, timeout: TimeInterval = timeout) async -> Outcome {
        if store.isSaving {
            switch await store.settled(timeout: timeout) {
            case .saved: break
            case .failed: return .failed
            case .cancelled: return .cancelled
            case .timedOut: return .timedOut
            }
        }
        guard !store.isSaving else { return .failed }
        return .ready(store.confirmed.map(CoachExpectedModel.init))
    }
}

/// Sending one chat message so its reply runs on the model shown: wait for
/// model saves, send with that model named, and if the server's saved model
/// differed when it arrived (a change landed in between), allow one resend.
/// Queued and ChatGPT sends keep the original model until confirmed again.
enum ChatSendFlow {
    enum Attempt: Equatable {
        /// The request went out and its outcome (reply or error) is handled.
        case sent
        /// The server ran nothing: 409 `model_changed`.
        case modelChanged
        /// The server ran nothing (409 `model_changed`) and Stop was pressed:
        /// the message goes back quietly, with no resend.
        case stopped
    }

    enum Result: Equatable {
        case sent
        /// Stopped, or the view went away, before anything ran: while waiting
        /// for a save, or as the server refused the request.
        case cancelled
        /// A model change failed to save, or took longer than the limit.
        case modelNotSaved
        /// The model changed under both tries.
        case modelChanged
    }

    @MainActor
    static func run(
        store: CoachModelStore,
        submittedModelPref: String? = nil,
        fromQueue: Bool = false,
        timeout: TimeInterval = ChatSendGate.timeout,
        waiting: (Bool) -> Void = { _ in },
        attempt: (CoachExpectedModel?) async -> Attempt
    ) async -> Result {
        let account = store.account
        for _ in 0..<2 {
            let saving = store.isSaving
            if saving { waiting(true) }
            let gate = await ChatSendGate.wait(store, timeout: timeout)
            if saving { waiting(false) }
            switch gate {
            case .cancelled: return .cancelled
            case .failed, .timedOut: return .modelNotSaved
            case .ready(let expected):
                // Stopped or gone before this try went out.
                if Task.isCancelled || account != store.account { return .cancelled }
                if let submittedModelPref {
                    let chatGPTPrefix = CoachModelProvider.chatGPT.preferencePrefix
                    let requiresSameModel = fromQueue || submittedModelPref.hasPrefix(chatGPTPrefix)
                        || expected?.modelPref.hasPrefix(chatGPTPrefix) == true
                    if requiresSameModel && (store.needsRefresh || expected?.modelPref != submittedModelPref) {
                        return .modelChanged
                    }
                }
                switch await attempt(expected) {
                case .sent: return .sent
                case .stopped: return .cancelled
                case .modelChanged: continue
                }
            }
        }
        return .modelChanged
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
        let selectedProvider = selection.selectedOption.provider
        if selectedProvider == .chatGPT { return selection.health(.chatGPT).detail(.chatGPT) }
        let provider = selectedProvider.rawValue
        guard let reasoning = phrase(selection) else { return provider }
        return "\(reasoning), \(provider)"
    }

    /// "High reasoning"; a Cursor on/off value already says "Reasoning on".
    static func phrase(_ selection: CoachModelSelection) -> String? {
        guard let label = selection.reasoningLabel else { return nil }
        return label.lowercased().hasPrefix("reasoning") ? label : "\(label) reasoning"
    }
}
