import SwiftUI

extension Notification.Name {
    static let coachDataDidSync = Notification.Name("com.georgenijo.coach.dataDidSync")
    static let coachSettingsDidChange = Notification.Name("com.georgenijo.coach.settingsDidChange")
}

/// The instructions someone has typed but the server doesn't hold yet.
///
/// Leaving the page saves them (`InstructionsSaver`), the way iOS treats a
/// single text setting: there is nothing to confirm and nothing to lose.
/// The draft is also written here as it is typed and removed only when the
/// server has it, so a save that fails after the page has gone, text over
/// the limit, or the app being closed mid-sentence all come back the next
/// time the page opens.
///
/// It belongs to whoever is signed in: signing out, an expired session and
/// starting or leaving the demo all remove it (`forgetAccount`), so one
/// account's text is never offered to, or saved into, another. And a draft
/// that was put back is only ever sent by the person: leaving the page
/// without touching it sends nothing.
struct InstructionsDraft {
    static let key = "coach.instructions.draft"
    /// The server's limit, in UTF-16 units.
    static let limit = 10_000

    var defaults: UserDefaults = .standard

    var text: String? { defaults.string(forKey: Self.key) }
    func keep(_ text: String) { defaults.set(text, forKey: Self.key) }
    func clear() { defaults.removeObject(forKey: Self.key) }

    /// The account is changing (sign-out, an expired session, the demo
    /// starting or ending): what was typed under it goes with it.
    static func forgetAccount(defaults: UserDefaults = .standard) {
        InstructionsDraft(defaults: defaults).clear()
    }

    /// Records what is in the editor: kept while it differs from what the
    /// server holds, removed once it doesn't.
    func track(_ text: String, saved: String) {
        if text == saved { clear() } else { keep(text) }
    }

    /// The draft to put back in the editor: one that differs from what the
    /// server holds. A draft equal to it is stale and is removed.
    func restoring(over saved: String) -> String? {
        guard let text else { return nil }
        guard text != saved else {
            clear()
            return nil
        }
        return text
    }

    static func fits(_ text: String) -> Bool { text.utf16.count <= limit }

    enum Leaving: Equatable {
        /// Nothing was changed, or nothing was loaded to change.
        case nothing
        /// Save this text now that the page is closing.
        case save(String)
        /// Too long to save: it stays as the draft and returns with the page.
        case keepDraft
    }

    /// What closing the page does with the editor's text.
    ///
    /// - Parameter restored: the unsaved draft this visit opened with, if it
    ///   opened with one. Leaving it exactly as it came back sends nothing:
    ///   it stays the draft until the person saves, edits or discards it.
    static func leaving(text: String, saved: String, loaded: Bool, restored: String? = nil) -> Leaving {
        guard loaded, text != saved, text != restored else { return .nothing }
        return fits(text) ? .save(text) : .keepDraft
    }

    /// Under the editor when it opened with a draft that was put back.
    static let restoredNote = "Your unsaved changes are back. Save to keep them, or discard them to go back to what Coach has."
    /// `restoredNote` while the draft is as it came back. Once it is edited
    /// it is an edit like any other, and `note` says leaving saves it, so
    /// only one of the two is ever shown.
    static func restoredNote(text: String, restored: String?) -> String? {
        restored != nil && text == restored ? restoredNote : nil
    }
    /// Under the editor group: what the text is for, and when it is saved.
    static func note(text: String, restored: String?) -> String {
        guard fits(text) else {
            return "That’s over the 10,000-character limit, so it can’t be saved yet. Shorten it and Coach will keep it."
        }
        let purpose = "These apply to future conversations alongside Coach’s own guidance."
        // A draft that came back is not sent by leaving, so it isn't promised.
        return text == restored ? purpose : purpose + " Saved when you leave this page."
    }
}

/// Saves instructions. It is not tied to the page, so a save started as the
/// page closes finishes after it has gone.
@MainActor
enum InstructionsSaver {
    /// Returns what the server stored, or nil when the save failed; the
    /// draft is removed only on success.
    @discardableResult
    static func save(_ text: String, api: APIClient, draft: InstructionsDraft = InstructionsDraft()) async -> String? {
        do {
            let saved: InstructionSettings = try await api.post(
                "/api/settings", body: InstructionSettings(systemPrompt: text))
            // Unless something newer was typed while this was being sent.
            if draft.text == text { draft.clear() }
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            return saved.systemPrompt
        } catch {
            return nil
        }
    }
}

struct CoachAccountSettings: View {
    @Environment(\.api) private var api
    @State private var instructions = ""
    @State private var originalInstructions = ""
    @State private var loaded = false
    @State private var loading = false
    @State private var saving = false
    @State private var message: String?
    /// The unsaved draft this visit opened with; nil once it is saved or
    /// discarded, or when the page opened with what the server holds.
    @State private var restored: String?
    @State private var savedCount = 0
    @Environment(\.dismiss) private var dismiss

    private let draft = InstructionsDraft()

    private var canSave: Bool {
        loaded && !saving && instructions != originalInstructions && InstructionsDraft.fits(instructions)
    }

    private var note: String { InstructionsDraft.note(text: instructions, restored: restored) }

    /// What went wrong, or that an untouched draft was put back.
    private var shownMessage: String? {
        message ?? InstructionsDraft.restoredNote(text: instructions, restored: restored)
    }

    var body: some View {
        SettingsPage(title: "Instructions") {
            SettingsNotedGroup(title: "Personal instructions", note: note) {
                TextEditor(text: $instructions)
                    .typeRole(.value)
                    .foregroundStyle(Theme.Palette.ink)
                    .scrollContentBackground(.hidden)
                    .disabled(!loaded || saving)
                    .frame(minHeight: 180)
                    // The editor insets its own text by 5 pt, and by 8 pt above.
                    .padding(.horizontal, InsetGroupMetrics.rowInset - 5)
                    .padding(.vertical, 6)
                    .background(alignment: .topLeading) {
                        if loaded, instructions.isEmpty {
                            Text("Tell Coach about your goals and constraints. For example: I play soccer on Thursdays. Keep answers short.")
                                .typeRole(.value)
                                .foregroundStyle(Theme.Palette.ink2)
                                .padding(.horizontal, InsetGroupMetrics.rowInset)
                                .padding(.vertical, 14)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("Coach instructions")
                    .accessibilityIdentifier("instructions-editor")
            }
            if shownMessage != nil || restored != nil {
                VStack(alignment: .leading, spacing: 12) {
                    if let shownMessage {
                        SettingsNote(shownMessage, color: Theme.Palette.ink)
                            .accessibilityIdentifier("instructions-message")
                    }
                    // Still the way back to what Coach has once the draft is edited.
                    if restored != nil {
                        InkLink(title: "Discard changes", chevron: false, action: discardRestored)
                            .padding(.horizontal, InsetGroupMetrics.rowInset)
                            .accessibilityIdentifier("instructions-discard")
                    }
                }
            }
            if !loaded {
                SettingsPrimaryAction(title: loading ? "Loading…" : "Try again", enabled: !loading) {
                    Task { await load() }
                }
            }
        }
        .modifier(SettingsSaveToolbar(enabled: canSave, busy: saving) { Task { await save() } })
        .sensoryFeedback(.success, trigger: savedCount)
        .task { if !loaded { await load() } }
        .onChange(of: instructions) { _, text in
            if loaded { draft.track(text, saved: originalInstructions) }
        }
        // Back, a back swipe, another tab: whatever closes the page saves it.
        .onDisappear(perform: saveOnLeaving)
    }

    private func saveOnLeaving() {
        guard !saving,
              case .save(let text) = InstructionsDraft.leaving(
                text: instructions, saved: originalInstructions, loaded: loaded, restored: restored)
        else { return }
        // The page may be coming back (another tab was opened over it), so
        // it is told the text is saved as soon as the server has it.
        let api = api, draft = draft
        Task { @MainActor in
            guard let saved = await InstructionsSaver.save(text, api: api, draft: draft) else { return }
            originalInstructions = saved
            if instructions == text { instructions = saved }
            restored = nil
            message = nil
        }
    }

    /// Back to what the server holds; the draft that was put back is dropped.
    private func discardRestored() {
        restored = nil
        message = nil
        instructions = originalInstructions
        draft.clear()
    }

    @MainActor
    private func load() async {
        guard !loading, !loaded else { return }
        loading = true
        defer { loading = false }
        do {
            let settings: InstructionSettings = try await api.get("/api/settings")
            originalInstructions = settings.systemPrompt
            if let unsaved = draft.restoring(over: settings.systemPrompt) {
                instructions = unsaved
                restored = unsaved
                message = nil
            } else {
                instructions = settings.systemPrompt
                restored = nil
                message = nil
            }
            loaded = true
        } catch {
            message = "Couldn’t load your instructions. Your saved settings have not changed."
        }
    }

    @MainActor
    private func save() async {
        guard loaded, !saving else { return }
        saving = true
        defer { saving = false }
        guard let saved = await InstructionsSaver.save(instructions, api: api, draft: draft) else {
            message = "Couldn’t save. Your draft is still here; please try again."
            return
        }
        instructions = saved
        originalInstructions = saved
        restored = nil
        message = nil
        // Back to Settings, whose Instructions row now quotes the saved
        // text: with the keyboard up, a note under the editor is hidden.
        savedCount += 1
        dismiss()
    }
}

struct InstructionSettings: Codable {
    let systemPrompt: String
    /// Read-only here: optional so an older server that omits it still
    /// decodes, and nil is never encoded, so saving instructions can't touch
    /// the unit.
    var distanceUnit: String? = nil
    /// False until a unit was saved; the server then reports its km default.
    /// Read-only, and nil when an older server doesn't send it.
    var distanceUnitSet: Bool? = nil
    /// The email of the signed-in account. Read-only; nil when Apple shared
    /// none, or when an older server doesn't send it.
    var accountEmail: String? = nil
    enum CodingKeys: String, CodingKey {
        case systemPrompt = "system_prompt"
        case distanceUnit = "distance_unit"
        case distanceUnitSet = "distance_unit_set"
        case accountEmail = "account_email"
    }
}

/// Unit Coach uses for every distance and pace it writes. Raw values match the
/// server's `distance_unit` setting.
enum CoachDistanceUnit: String, CaseIterable, Identifiable {
    case kilometers = "km"
    case miles = "mi"

    var id: String { rawValue }
    var label: String { self == .miles ? "Miles" : "Kilometers" }

    /// Missing or unrecognized values (older server, future unit) read as the
    /// server default, kilometers.
    init(serverValue: String?) {
        self = serverValue.flatMap(CoachDistanceUnit.init(rawValue:)) ?? .kilometers
    }
}

struct DistanceUnitUpdate: Encodable {
    let distanceUnit: String
    enum CodingKeys: String, CodingKey { case distanceUnit = "distance_unit" }
}

struct ProviderKeyState: Decodable {
    let present: Bool
    let masked: String?
    let fallbackAvailable: Bool
    enum CodingKeys: String, CodingKey {
        case present, masked
        case fallbackAvailable = "fallback_available"
    }
}

private struct ProviderKeySave: Encodable { let key: String }
private struct ProviderKeyResult: Decodable { let ok: Bool; let code: String? }

struct ProviderKeysView: View {
    var body: some View {
        SettingsPage(title: "Provider keys") {
            SettingsNotedGroup(title: "Your ChatGPT plan", note: "Sign in with your ChatGPT account to use your plan’s models.") {
                NavigationLink { ChatGPTConnectionSettings() } label: { SettingsRow(title: "ChatGPT", chevron: true) }
                    .buttonStyle(MarginRowButtonStyle())
            }
            InsetGroup(title: "Provider keys") {
                NavigationLink { ProviderKeySettings(provider: .anthropic) } label: {
                    SettingsRow(title: "Anthropic", chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
                InsetGroupDivider()
                NavigationLink { ProviderKeySettings(provider: .cursor) } label: {
                    SettingsRow(title: "Cursor", chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
            }
        }
    }
}

/// What a provider's own page says about its key, in the same words as its
/// row in Settings.
enum ProviderKeyWording {
    /// Whose key answers for this provider.
    static func title(_ state: ProviderKeyState) -> String {
        state.present ? "Your key" : state.fallbackAvailable ? "Shared key" : "No key"
    }

    /// The masked key, or where the key comes from.
    static func detail(_ state: ProviderKeyState) -> String {
        if state.present { return state.masked ?? "Saved" }
        return state.fallbackAvailable ? "Coach is using the shared key" : "Add a key to use this provider’s models"
    }

    /// Under the key field.
    static let saveNote = "Coach checks the key before saving it, then shows only its first and last few characters."

    /// Under "Remove personal key": what Coach uses for this provider afterwards.
    static func removeNote(_ provider: CoachModelProvider, sharedKey: Bool) -> String {
        sharedKey
            ? "Coach goes back to the shared \(provider.rawValue) key. Your chosen model stays the same."
            : "\(provider.rawValue) models stop working until you add a key. Your chosen model stays the same."
    }

    /// Why a key wasn't saved.
    static func rejected(_ provider: CoachModelProvider, code: String?) -> String {
        code == "invalid_key"
            ? "\(provider.rawValue) didn’t accept that key. Check you copied all of it."
            : "Couldn’t check the key with \(provider.rawValue), so it wasn’t saved. Try again in a moment."
    }

    /// The one place the whole problem is said: the page that fixes it.
    static func problem(_ health: CoachProviderHealth?, provider: CoachModelProvider) -> String? {
        guard let health, !health.isWorking, health != .notConfigured else { return nil }
        return health.detail(provider)
    }
}

struct ProviderKeySettings: View {
    let provider: CoachModelProvider
    @Environment(\.api) private var api
    @State private var state: ProviderKeyState?
    @State private var key = ""
    @State private var busy = false
    @State private var message: String?
    /// The message says a key wasn't saved or removed.
    @State private var messageIsFailure = false
    @State private var confirmingRemoval = false
    @State private var loadFailed = false
    @State private var savedCount = 0
    @FocusState private var keyFocused: Bool

    private var path: String {
        provider == .anthropic ? "/api/me/anthropic-key" : "/api/me/cursor-key"
    }

    /// The provider's state as Settings shows it, once the models have loaded.
    private var health: CoachProviderHealth? {
        let store = CoachModelStore.shared
        return store.hasLoadedSettings ? store.selection.health(provider) : nil
    }

    private var canSave: Bool {
        !busy && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        SettingsPage(title: provider.rawValue) {
            InsetGroup(title: "Connection") {
                if let state {
                    SettingsRow(title: ProviderKeyWording.title(state), detail: ProviderKeyWording.detail(state),
                                value: health?.title,
                                valueColor: health.map(ProviderHealthLabel.color) ?? Theme.Palette.ink2,
                                valueSymbol: health?.symbol,
                                problem: ProviderKeyWording.problem(health, provider: provider))
                        .accessibilityIdentifier("provider-key-status")
                } else if loadFailed {
                    Button { Task { await load() } } label: {
                        SettingsRow(title: "Status unavailable", detail: "Couldn’t load this provider’s key.",
                                    value: "Retry", accessory: .refresh)
                    }
                    .buttonStyle(MarginRowButtonStyle())
                    .disabled(busy)
                } else {
                    SettingsRow(title: "Checking…")
                }
            }
        } aside: {
            VStack(alignment: .leading, spacing: 8) {
                InsetGroup(title: state?.present == true ? "Replace key" : "Add key") {
                    KeyField(label: "\(provider.rawValue) API key", text: $key, focused: $keyFocused,
                             submitLabel: .done, identifier: "provider-key") {
                        if canSave { Task { await save() } }
                    }
                    .disabled(busy)
                }
                // What came of the key is the first line under its field.
                if let message {
                    KeyFieldNote(text: message, failed: messageIsFailure)
                        .accessibilityIdentifier("provider-key-message")
                }
                SettingsNote(ProviderKeyWording.saveNote)
            }
            if state?.present == true {
                SettingsNotedGroup(
                    title: nil,
                    note: ProviderKeyWording.removeNote(provider, sharedKey: state?.fallbackAvailable == true)
                ) {
                    Button(role: .destructive) { confirmingRemoval = true } label: {
                        SettingsRow(title: "Remove personal key", titleColor: Theme.Palette.danger)
                    }
                    .buttonStyle(MarginRowButtonStyle())
                    .disabled(busy)
                }
            }
        }
        .modifier(SettingsSaveToolbar(enabled: canSave, busy: busy) { Task { await save() } })
        .sensoryFeedback(.success, trigger: savedCount)
        .task { await load() }
        .onDisappear { key = "" }
        // A note about the last key says nothing about the one being typed.
        .onChange(of: key) { _, text in if !text.isEmpty { message = nil } }
        .alert("Remove your \(provider.rawValue) key?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove key", role: .destructive) { Task { await remove() } }
        }
    }

    @MainActor
    private func load() async {
        do {
            state = try await api.get(path)
            loadFailed = false
        } catch {
            if !APIError.isCancellation(error) { loadFailed = state == nil }
        }
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result: ProviderKeyResult = try await api.post(path, body: ProviderKeySave(key: key.trimmingCharacters(in: .whitespacesAndNewlines)))
            guard result.ok else {
                message = ProviderKeyWording.rejected(provider, code: result.code)
                messageIsFailure = true
                return
            }
            key = ""
            // The keyboard goes, so the note and the new status are in view.
            keyFocused = false
            savedCount += 1
            message = "Key saved."
            messageIsFailure = false
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            await load()
        } catch {
            message = "Couldn’t save the key. Check its format and your connection, then try again."
            messageIsFailure = true
        }
    }

    @MainActor
    private func remove() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let _: ProviderKeyState = try await api.delete(path)
            message = "Personal key removed."
            messageIsFailure = false
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            await load()
        } catch {
            message = "Couldn’t remove the key. Please try again."
            messageIsFailure = true
        }
    }
}
