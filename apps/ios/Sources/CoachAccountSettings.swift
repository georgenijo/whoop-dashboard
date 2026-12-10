import SwiftUI

extension Notification.Name {
    static let coachDataDidSync = Notification.Name("com.georgenijo.coach.dataDidSync")
    static let coachSettingsDidChange = Notification.Name("com.georgenijo.coach.settingsDidChange")
}

struct CoachAccountSettings: View {
    @Environment(\.api) private var api
    @State private var instructions = ""
    @State private var originalInstructions = ""
    @State private var loaded = false
    @State private var loading = false
    @State private var saving = false
    @State private var message: String?
    @State private var savedCount = 0
    @Environment(\.dismiss) private var dismiss

    private var canSave: Bool {
        loaded && !saving && instructions != originalInstructions && instructions.utf16.count <= 10_000
    }

    var body: some View {
        SettingsPage(title: "Instructions") {
            SettingsNotedGroup(
                title: "Personal instructions",
                note: "These apply to future conversations alongside Coach’s own guidance. Up to 10,000 characters."
            ) {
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
                                .foregroundStyle(Theme.Palette.ink3)
                                .padding(.horizontal, InsetGroupMetrics.rowInset)
                                .padding(.vertical, 14)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("Coach instructions")
                    .accessibilityIdentifier("instructions-editor")
            }
            if let message {
                SettingsNote(message, color: Theme.Palette.ink)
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
    }

    @MainActor
    private func load() async {
        guard !loading, !loaded else { return }
        loading = true
        defer { loading = false }
        do {
            let settings: InstructionSettings = try await api.get("/api/settings")
            instructions = settings.systemPrompt
            originalInstructions = settings.systemPrompt
            loaded = true
            message = nil
        } catch {
            message = "Couldn’t load your instructions. Your saved settings have not changed."
        }
    }

    @MainActor
    private func save() async {
        guard loaded, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let saved: InstructionSettings = try await api.post(
                "/api/settings", body: InstructionSettings(systemPrompt: instructions)
            )
            instructions = saved.systemPrompt
            originalInstructions = saved.systemPrompt
            message = nil
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            // Back to Settings, whose Instructions row now quotes the saved
            // text: with the keyboard up, a note under the editor is hidden.
            savedCount += 1
            dismiss()
        } catch {
            message = "Couldn’t save. Your draft is still here; please try again."
        }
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
    enum CodingKeys: String, CodingKey {
        case systemPrompt = "system_prompt"
        case distanceUnit = "distance_unit"
        case distanceUnitSet = "distance_unit_set"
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
        if state.present { return state.masked ?? "Saved to your account" }
        return state.fallbackAvailable ? "Coach is using the shared key" : "Add a key to use this provider’s models"
    }

    /// The sentence Settings shows on the provider's row when it can't answer.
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
            SettingsNotedGroup(
                title: state?.present == true ? "Replace key" : "Add key",
                note: "Your key is validated before it is saved to your account. Only a masked value is returned."
            ) {
                SecureField("API key", text: $key)
                    .typeRole(.value)
                    .foregroundStyle(Theme.Palette.ink)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($keyFocused)
                    .onSubmit { if canSave { Task { await save() } } }
                    .disabled(busy)
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("provider-key-field")
            }
            if let message {
                SettingsNote(message, color: Theme.Palette.ink)
                    .accessibilityIdentifier("provider-key-message")
            }
            if state?.present == true {
                SettingsNotedGroup(
                    title: nil,
                    note: "Removing your key uses the shared key if one is configured. It does not switch providers."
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
                message = result.code == "invalid_key" ? "The provider rejected this key. Check it and try again." : "The provider could not validate the key. Nothing was saved."
                return
            }
            key = ""
            // The keyboard goes, so the note and the new status are in view.
            keyFocused = false
            savedCount += 1
            message = "Key saved."
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            await load()
        } catch {
            message = "Couldn’t save the key. Check its format and your connection, then try again."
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
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
            await load()
        } catch {
            message = "Couldn’t remove the key. Please try again."
        }
    }
}
