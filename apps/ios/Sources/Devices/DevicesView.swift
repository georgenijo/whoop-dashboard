import SwiftUI

/// Settings → Devices: every device with its state, and the one control that
/// matters, which connected device is the main one. The main device supplies
/// sleep, recovery, HRV, resting heart rate and strain; every other device
/// adds workouts. Reached only when `/api/me/devices` answers (an older server
/// 404s it).
struct DevicesView: View {
    @Environment(\.api) private var api

    @State private var showsSetupPreview = false
    @State private var devices: ConnectedDevices?
    @State private var loadFailed = false
    @State private var saving = false
    @State private var connecting = false
    @State private var message: String?
    @State private var showsGarminKey = false

    var body: some View {
        SettingsPage(title: "Devices") {
            if let devices {
                mainSection(devices)
                devicesSection(devices)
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
        .sheet(isPresented: $showsGarminKey) {
            ScrollView {
                GarminKeyEntryView(
                    submit: { key in await connectGarmin(key: key) },
                    backTitle: "Cancel",
                    onBack: { showsGarminKey = false },
                    onFinish: { showsGarminKey = false })
                    .padding(.horizontal, 24)
                    .padding(.top, 32)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .background(Theme.Palette.canvas)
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

    /// The main device's name with the choice under it. With two or more
    /// connected devices the choice is a `Lens`; with one, its name stands.
    @ViewBuilder
    private func mainSection(_ devices: ConnectedDevices) -> some View {
        let choices = DevicesPresentation.mainChoices(devices)
        SettingsNotedGroup(
            title: "Main device",
            note: "Your main device supplies your sleep, recovery, HRV, resting heart rate and strain. Every other device you connect adds workouts. Switching keeps your history."
        ) {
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
                SettingsRow(title: only.label, detail: "Connect a second device to switch.")
            } else {
                SettingsRow(title: "None yet", detail: "Connect Whoop, Garmin or Apple Health to choose a main device.")
            }
        }
    }

    // MARK: Devices

    private func devicesSection(_ devices: ConnectedDevices) -> some View {
        let shown = DevicesPresentation.shown(devices)
        return InsetGroup(title: "Devices") {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, device in
                if index > 0 { InsetGroupDivider() }
                row(device)
            }
        }
    }

    /// A device's row, which is also its one action: Whoop opens its
    /// connection, Garmin its key, and an Apple Health that isn't connected
    /// asks for Health access.
    @ViewBuilder
    private func row(_ device: ConnectedDevice) -> some View {
        let state = device.isMain ? "Main" : DevicesPresentation.status(device)
        Group {
            switch device.id {
            case ConnectedDevice.whoopID:
                NavigationLink { WhoopConnectionPage() } label: {
                    SettingsRow(title: device.label, detail: DevicesPresentation.detail(device), value: state, chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
            case ConnectedDevice.garminID:
                Button { showsGarminKey = true } label: {
                    SettingsRow(title: device.label,
                                detail: DevicesPresentation.detail(device) + (device.connected ? " Tap to replace the key." : ""),
                                value: device.connected ? state : "Connect", chevron: true,
                                valueColor: device.connected ? Theme.Palette.ink2 : Theme.Palette.ink)
                }
                .buttonStyle(MarginRowButtonStyle())
            case ConnectedDevice.appleHealthID where !device.connected:
                Button { Task { await connectAppleHealth() } } label: {
                    SettingsRow(title: device.label, detail: DevicesPresentation.detail(device),
                                value: connecting ? "Connecting…" : "Connect",
                                valueColor: Theme.Palette.ink, accessory: connecting ? .busy : .chevron)
                }
                .buttonStyle(MarginRowButtonStyle())
                .disabled(connecting)
            default:
                SettingsRow(title: device.label, detail: DevicesPresentation.detail(device), value: state)
            }
        }
        .accessibilityIdentifier("device-\(device.id)")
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
        } catch {
            if APIError.isCancellation(error) { return }
            message = DevicesPresentation.message(for: error)
        }
    }

    /// Pasting a key from Settings: connect, and make Garmin the main device
    /// only when the person has none yet. Someone with a main device already
    /// switches with the toggle above.
    @MainActor
    private func connectGarmin(key: String) async -> DeviceOnboardingOutcome {
        let service = DevicesService(api: api)
        do {
            try await service.connectGarmin(key: key)
        } catch {
            if APIError.isCancellation(error) { return .unchanged }
            return .stay(message: DevicesPresentation.garminMessage(for: error), appleHealthPending: false)
        }
        NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
        do {
            if devices?.mainDevice == nil { _ = try await service.setMain(ConnectedDevice.garminID) }
            await load()
        } catch {
            await load()
            return .stay(message: DevicesPresentation.garminNotMainMessage, appleHealthPending: true)
        }
        return .finished
    }

    @MainActor
    private func connectAppleHealth() async {
        guard !connecting else { return }
        connecting = true
        message = nil
        defer { connecting = false }
        do {
            let latest = try await DevicesService(api: api).connectAppleHealth()
            if let latest { devices = latest }
            if latest?.device(ConnectedDevice.appleHealthID)?.connected == true {
                NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
            } else {
                message = "Health access is set, but no Apple Health data has reached Coach yet. Wear your watch, then check back."
            }
        } catch {
            if APIError.isCancellation(error) { return }
            message = "Couldn’t check Apple Health. Try again."
        }
    }
}
