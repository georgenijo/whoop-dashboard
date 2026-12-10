import SwiftUI

/// Settings → Devices: every device with its state, and the one control that
/// matters, which connected device is the main one. The main device supplies
/// sleep, recovery, HRV, resting heart rate and strain; every other device
/// adds workouts. Reached only when the server has Multiple devices on.
struct DevicesView: View {
    /// The server confirmed this account is the admin (it can read
    /// `/api/feature-flags`); only then is "Preview setup" offered.
    var isAdmin = false

    @Environment(\.api) private var api

    @State private var showsSetupPreview = false
    @State private var devices: ConnectedDevices?
    @State private var loadFailed = false
    @State private var saving = false
    @State private var connecting = false
    @State private var message: String?
    @State private var showsGarminKey = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Your main device supplies your sleep, recovery, HRV, resting heart rate and strain. Every other device you connect adds workouts.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 20)
                if let devices {
                    mainSection(devices)
                    devicesSection(devices)
                } else if loadFailed {
                    Text("Couldn’t load your devices.")
                        .typeRole(.rowLabel)
                        .foregroundStyle(Theme.Palette.ink)
                    InkTextButton("Retry") { Task { await load() } }
                } else {
                    ProgressView()
                }
                if let message {
                    Text(message)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .accessibilityIdentifier("devices-message")
                }
                if isAdmin { previewSetupRow }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(Theme.Palette.canvas)
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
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

    /// Admin only: replays "What do you wear?" without changing anything.
    private var previewSetupRow: some View {
        Button { showsSetupPreview = true } label: {
            SettingsRow(title: "Preview setup",
                        detail: "See the first-time device choice. Nothing is saved.", chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .padding(.top, 24)
        .accessibilityIdentifier("devices-preview-setup")
    }

    // MARK: Main device

    @ViewBuilder
    private func mainSection(_ devices: ConnectedDevices) -> some View {
        let choices = DevicesPresentation.mainChoices(devices)
        VStack(alignment: .leading, spacing: 0) {
            Text("Main device")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            if choices.count >= 2 {
                Lens(
                    options: choices.map(\.id),
                    selection: Binding(
                        get: { devices.mainDevice ?? choices[0].id },
                        set: { id in Task { await choose(id) } }),
                    title: { id in choices.first { $0.id == id }?.label ?? id })
                    .disabled(saving)
                    .accessibilityIdentifier("devices-main-toggle")
                Text("Switching changes which device your sleep and recovery come from. Your history stays.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let only = choices.first {
                Text(only.label)
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                    .padding(.vertical, 8)
                Text("Connect Whoop, Garmin or Apple Health as a second device to switch.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            } else {
                Text("Connect Whoop, Garmin or Apple Health to choose a main device.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
        }
        .padding(.bottom, 24)
    }

    // MARK: Devices

    @ViewBuilder
    private func devicesSection(_ devices: ConnectedDevices) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Devices")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(DevicesPresentation.shown(devices)) { device in
                row(device)
            }
        }
    }

    @ViewBuilder
    private func row(_ device: ConnectedDevice) -> some View {
        let title = SettingsRow(
            title: device.label,
            detail: DevicesPresentation.detail(device),
            value: device.isMain ? "Main" : DevicesPresentation.status(device),
            chevron: device.id == ConnectedDevice.whoopID)
        VStack(alignment: .leading, spacing: 0) {
            switch device.id {
            case ConnectedDevice.whoopID:
                NavigationLink { WhoopConnectionPage() } label: { title }
                    .buttonStyle(MarginRowButtonStyle())
            default:
                title
            }
            if device.id == ConnectedDevice.appleHealthID, !device.connected {
                InkTextButton(connecting ? "Connecting…" : "Connect Apple Health") {
                    Task { await connectAppleHealth() }
                }
                .disabled(connecting)
                .padding(.top, -8)
            }
            if device.id == ConnectedDevice.garminID {
                InkTextButton(device.connected ? "Replace Garmin key" : "Connect Garmin") {
                    showsGarminKey = true
                }
                .padding(.top, -8)
                .accessibilityIdentifier("devices-garmin-key")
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
