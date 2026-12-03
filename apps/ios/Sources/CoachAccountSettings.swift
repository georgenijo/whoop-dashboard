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
    @State private var distanceUnit = CoachDistanceUnit.kilometers
    @State private var savingUnit = false

    private var distanceBinding: Binding<CoachDistanceUnit> {
        Binding(
            get: { distanceUnit },
            set: { next in
                guard next != distanceUnit else { return }
                Task { await saveDistanceUnit(next) }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $instructions)
                    .disabled(!loaded || saving)
                    .frame(minHeight: 180)
                    .accessibilityLabel("Coach instructions")
                Button(saving ? "Saving…" : "Save instructions") {
                    Task { await save() }
                }
                .disabled(!loaded || saving || instructions == originalInstructions || instructions.utf16.count > 10_000)
            } header: {
                Text("Personal instructions")
            } footer: {
                Text("Tell Coach about your goals, preferences, or constraints. These instructions apply to future conversations alongside its coaching guidance. Up to 10,000 characters.")
            }
            Section {
                Picker("Distance units", selection: distanceBinding) {
                    ForEach(CoachDistanceUnit.allCases) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
                .disabled(!loaded || savingUnit)
            } footer: {
                Text("Coach reports every distance and pace in miles or kilometers, whichever you pick.")
            }
            if let message {
                Section { Text(message).foregroundStyle(Theme.Palette.fg2) }
            }
            if !loaded {
                Section {
                    Button(loading ? "Loading instructions…" : "Retry loading instructions") { Task { await load() } }
                        .disabled(loading)
                }
            }
            Section("Provider keys") {
                NavigationLink("Anthropic") { ProviderKeySettings(provider: .anthropic) }
                NavigationLink("Cursor") { ProviderKeySettings(provider: .cursor) }
            }
        }
        .navigationTitle("Coach preferences")
        .navigationBarTitleDisplayMode(.inline)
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
            distanceUnit = CoachDistanceUnit(serverValue: settings.distanceUnit)
            loaded = true
            message = nil
        } catch {
            message = "Couldn’t load your instructions. Your saved settings have not changed."
        }
    }

    @MainActor
    private func saveDistanceUnit(_ next: CoachDistanceUnit) async {
        guard loaded, !savingUnit else { return }
        savingUnit = true
        defer { savingUnit = false }
        let previous = distanceUnit
        distanceUnit = next
        do {
            let saved: InstructionSettings = try await api.post(
                "/api/settings", body: DistanceUnitUpdate(distanceUnit: next.rawValue)
            )
            distanceUnit = CoachDistanceUnit(serverValue: saved.distanceUnit)
            message = nil
        } catch {
            distanceUnit = previous
            message = "Couldn’t save your distance units. Please try again."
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
            message = "Instructions saved."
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
    enum CodingKeys: String, CodingKey {
        case systemPrompt = "system_prompt"
        case distanceUnit = "distance_unit"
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
        Form {
            Section("Provider keys") {
                NavigationLink("Anthropic") { ProviderKeySettings(provider: .anthropic) }
                NavigationLink("Cursor") { ProviderKeySettings(provider: .cursor) }
            }
        }
        .navigationTitle("Provider keys")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProviderKeySettings: View {
    let provider: CoachModelProvider
    @Environment(\.api) private var api
    @State private var state: ProviderKeyState?
    @State private var key = ""
    @State private var busy = false
    @State private var message: String?
    @State private var confirmingRemoval = false

    private var path: String {
        provider == .anthropic ? "/api/me/anthropic-key" : "/api/me/cursor-key"
    }

    var body: some View {
        Form {
            Section("Connection") {
                if let state {
                    Text(state.present ? "Personal key connected" : state.fallbackAvailable ? "Using the shared provider key" : "No key configured")
                    if let masked = state.masked { Text(masked).font(.caption.monospaced()) }
                } else {
                    Text("Status unavailable")
                    Button("Retry") { Task { await load() } }.disabled(busy)
                }
            }
            Section {
                SecureField("New API key", text: $key)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(busy)
                Button(busy ? "Working…" : "Validate and save key") { Task { await save() } }
                    .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if state?.present == true {
                    Button("Remove personal key", role: .destructive) { confirmingRemoval = true }
                        .disabled(busy)
                }
            } footer: {
                Text("Your key is validated before it is saved to your account. Only a masked value is returned. Removing a personal key uses the shared key if one is configured; it does not switch providers.")
            }
            if let message { Section { Text(message) } }
        }
        .navigationTitle(provider.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { key = "" }
        .confirmationDialog("Remove your \(provider.rawValue) key?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove key", role: .destructive) { Task { await remove() } }
        }
    }

    @MainActor
    private func load() async {
        do { state = try await api.get(path) }
        catch { message = "Couldn’t load provider status. Please try again." }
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
