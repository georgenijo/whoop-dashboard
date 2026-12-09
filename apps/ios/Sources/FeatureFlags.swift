import SwiftUI

extension Notification.Name {
    /// Posted after an admin changes a feature flag override, so screens whose
    /// content depends on a flag can reload without waiting for a relaunch.
    static let coachFeatureFlagsDidChange = Notification.Name("com.georgenijo.coach.featureFlagsDidChange")
}

/// One row of `GET /api/feature-flags`.
struct FeatureFlag: Decodable, Identifiable, Equatable {
    let key: String
    let label: String
    let description: String
    let group: String
    /// What the server is doing right now.
    let enabled: Bool
    /// "override" or "env".
    let source: String
    /// What the env var alone gives; the value a reset returns to.
    let envDefault: Bool
    let override: Bool?

    var id: String { key }
    var isOverride: Bool { source == "override" }

    enum CodingKeys: String, CodingKey {
        case key, label, description, group, enabled, source, override
        case envDefault = "env_default"
    }
}

struct FeatureFlagList: Decodable {
    let flags: [FeatureFlag]
}

enum FeatureFlagOverride: String, Encodable {
    case on, off
    case reset = "default"
}

struct FeatureFlagUpdate: Encodable, Equatable {
    let key: String
    let override: FeatureFlagOverride
}

private struct FeatureFlagUpdateResponse: Decodable {
    let flag: FeatureFlag
}

/// Pure presentation logic, kept out of the view for tests.
enum FeatureFlagsPresentation {
    struct Group: Equatable {
        let title: String
        let flags: [FeatureFlag]
    }

    static func groups(_ flags: [FeatureFlag]) -> [Group] {
        let pages = flags.filter { $0.group == "page" }
        let rest = flags.filter { $0.group != "page" }
        return [Group(title: "Pages", flags: pages), Group(title: "Cards and tools", flags: rest)]
            .filter { !$0.flags.isEmpty }
    }

    static func sourceLabel(_ flag: FeatureFlag) -> String {
        flag.isOverride
            ? "Override · default \(flag.envDefault ? "on" : "off")"
            : "Env default"
    }

    /// What the app should do for `key` given the server's answer; Coach Lab
    /// forces its experiment flags on (see `BuildVariant`).
    static func isEnabled(_ key: String, serverValue: Bool) -> Bool {
        BuildVariant.effectiveFlag(key, serverValue: serverValue)
    }

    static func overrideCount(_ flags: [FeatureFlag]) -> Int {
        flags.filter(\.isOverride).count
    }

    static func summary(_ flags: [FeatureFlag]) -> String {
        let on = flags.filter(\.enabled).count
        let overrides = overrideCount(flags)
        let overrideText = overrides == 1 ? "1 override" : "\(overrides) overrides"
        return "\(on) of \(flags.count) on · \(overrideText)"
    }

    static func replacing(_ flags: [FeatureFlag], with flag: FeatureFlag) -> [FeatureFlag] {
        flags.map { $0.key == flag.key ? flag : $0 }
    }

    /// A reload may replace the list only if no write started or finished
    /// while it was in flight; otherwise its snapshot predates that write.
    static func shouldApplyReload(startedAt: Int, current: Int, writeInFlight: Bool) -> Bool {
        startedAt == current && !writeInFlight
    }

    /// The server answers 404 (and never 403) to anyone who isn't the admin,
    /// so either means "hide the section", not "show an error".
    static func isNotAdmin(_ error: Error) -> Bool {
        if case APIError.serverError(let code) = error { return code == 404 || code == 403 }
        return false
    }
}

struct FeatureFlagsService {
    let api: APIClient

    /// The flags, or nil when this account isn't the admin.
    func load() async throws -> [FeatureFlag]? {
        do {
            let list: FeatureFlagList = try await api.get("/api/feature-flags")
            return list.flags
        } catch {
            if FeatureFlagsPresentation.isNotAdmin(error) { return nil }
            throw error
        }
    }

    func set(_ key: String, _ override: FeatureFlagOverride) async throws -> FeatureFlag {
        let response: FeatureFlagUpdateResponse = try await api.post(
            "/api/feature-flags",
            body: FeatureFlagUpdate(key: key, override: override)
        )
        return response.flag
    }
}

/// Settings → Features. Reached only when the server confirmed admin access.
struct FeatureFlagsView: View {
    @Environment(\.api) private var api
    @State private var flags: [FeatureFlag]
    @State private var pending: String?
    @State private var message: String?
    /// Bumped by every write. A reload that started before a write finished
    /// carries an older list, so it is dropped instead of overwriting the save.
    @State private var writeGeneration = 0

    init(flags: [FeatureFlag]) {
        _flags = State(initialValue: flags)
    }

    var body: some View {
        Form {
            Section {
                Text("Turn features on or off for everyone, without a restart. An override wins over the server’s env var until you reset it. Only you can see this.")
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg2)
            }
            ForEach(FeatureFlagsPresentation.groups(flags), id: \.title) { group in
                Section(group.title) {
                    ForEach(group.flags) { flag in row(flag) }
                }
            }
            if let message {
                Section {
                    Text(message)
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.danger)
                }
            }
        }
        .navigationTitle("Features")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
    }

    private func row(_ flag: FeatureFlag) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { flag.enabled },
                set: { value in Task { await update(flag.key, value ? .on : .off) } }
            )) {
                Text(flag.label)
                    .font(Theme.FontStyle.sans(15, weight: .medium))
            }
            .disabled(pending != nil)
            Text(flag.description)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.sm) {
                Text(FeatureFlagsPresentation.sourceLabel(flag))
                    .font(Theme.FontStyle.mono(12))
                    .foregroundStyle(flag.isOverride ? Theme.Palette.accent : Theme.Palette.fg3)
                if flag.isOverride {
                    Spacer()
                    Button("Reset to default") { Task { await update(flag.key, .reset) } }
                        .font(Theme.FontStyle.sans(13, weight: .medium))
                        .buttonStyle(.borderless)
                        .disabled(pending != nil)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    @MainActor
    private func update(_ key: String, _ override: FeatureFlagOverride) async {
        guard pending == nil else { return }
        pending = key
        message = nil
        writeGeneration += 1
        defer { pending = nil }
        do {
            let flag = try await FeatureFlagsService(api: api).set(key, override)
            writeGeneration += 1
            flags = FeatureFlagsPresentation.replacing(flags, with: flag)
            NotificationCenter.default.post(name: .coachFeatureFlagsDidChange, object: nil)
        } catch {
            message = "Couldn’t update that feature. Check your connection and try again."
        }
    }

    @MainActor
    private func reload() async {
        let generation = writeGeneration
        do {
            let latest = try await FeatureFlagsService(api: api).load()
            guard FeatureFlagsPresentation.shouldApplyReload(
                startedAt: generation, current: writeGeneration, writeInFlight: pending != nil
            ), let latest else { return }
            flags = latest
        } catch {
            if APIError.isCancellation(error) { return }
            message = "Couldn’t load features. Pull to try again."
        }
    }
}
