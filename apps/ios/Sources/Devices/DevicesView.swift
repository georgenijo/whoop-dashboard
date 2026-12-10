import SwiftUI

/// Settings → Main device: which connected device is the main one. The main
/// device supplies sleep, recovery, HRV, resting heart rate and strain; every
/// other device adds workouts. The devices themselves, and connecting them,
/// are rows in Settings. Reached only when `/api/me/devices` answers (an older
/// server 404s it).
struct DevicesView: View {
    @Environment(\.api) private var api

    @State private var showsSetupPreview = false
    @State private var devices: ConnectedDevices?
    @State private var loadFailed = false
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        SettingsPage(title: "Main device") {
            if let devices {
                mainSection(devices)
            } else if loadFailed {
                InsetGroup(title: nil) {
                    Button { Task { await load() } } label: {
                        SettingsRow(title: "Couldn’t load your devices", value: "Retry", accessory: .refresh)
                    }
                    .buttonStyle(MarginRowButtonStyle())
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 88)
            }
            if let message {
                SettingsNote(message, color: Theme.Palette.ink)
                    .accessibilityIdentifier("devices-message")
            }
            #if DEBUG || COACH_LAB
            previewSetupRow
            #endif
        }
        .fullScreenCover(isPresented: $showsSetupPreview) {
            DeviceOnboardingView(mode: .preview) { showsSetupPreview = false }
                .environment(\.api, api)
        }
        .trackScreen("devices", tab: "today")
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load() }
        }
    }

    // MARK: Preview setup

    #if DEBUG || COACH_LAB
    /// Debug and Coach Lab builds only: replays "What do you wear?" without
    /// changing anything.
    private var previewSetupRow: some View {
        InsetGroup(title: nil) {
            Button { showsSetupPreview = true } label: {
                SettingsRow(title: "Preview setup",
                            detail: "See the first-time device choice. Nothing is saved.", chevron: true)
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityIdentifier("devices-preview-setup")
        }
    }
    #endif

    // MARK: Main device

    /// With two or more connected devices the choice is a `Lens`; with one,
    /// its name stands and nothing is said about switching.
    @ViewBuilder
    private func mainSection(_ devices: ConnectedDevices) -> some View {
        let choices = DevicesPresentation.mainChoices(devices)
        SettingsNotedGroup(title: nil, note: DevicesPresentation.mainDeviceNote(canSwitch: choices.count >= 2)) {
            if choices.count >= 2 {
                Lens(
                    options: choices.map(\.id),
                    selection: Binding(
                        get: { devices.mainDevice ?? choices[0].id },
                        set: { id in Task { await choose(id) } }),
                    title: { id in choices.first { $0.id == id }?.label ?? id })
                    .disabled(saving)
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("devices-main-toggle")
            } else if let only = choices.first {
                SettingsRow(title: only.label, detail: "Connect a second device in Settings to switch.")
            } else {
                SettingsRow(title: "None yet", detail: "Connect Whoop, Garmin or Apple Health in Settings first.")
            }
        }
    }

    // MARK: Actions

    @MainActor
    private func load() async {
        do {
            let latest = try await DevicesService(api: api).load()
            devices = latest
            loadFailed = latest == nil
        } catch {
            if APIError.isCancellation(error) { return }
            if devices == nil { loadFailed = true }
        }
    }

    @MainActor
    private func choose(_ id: String) async {
        guard !saving, devices?.mainDevice != id else { return }
        saving = true
        message = nil
        defer { saving = false }
        do {
            devices = try await DevicesService(api: api).setMain(id)
            NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
        } catch {
            if APIError.isCancellation(error) { return }
            message = DevicesPresentation.message(for: error)
        }
    }
}
