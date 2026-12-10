import SwiftUI

/// How the "What do you wear?" flow runs. `.live` is the real thing. `.preview`
/// (admin only, from Settings → Devices) shows every screen exactly as a new
/// person sees it, but nothing is written or requested: no device change, no
/// Whoop sign-in, no Health prompt, and the "later" choice is not remembered.
enum DeviceOnboardingMode: Equatable {
    case live
    case preview
    #if DEBUG || COACH_LAB
    /// Coach Lab's demo: the same screens, answered from the demo's in-memory state.
    case demo
    #endif
}

/// What a choice did to the screen.
enum DeviceOnboardingOutcome: Equatable {
    /// The person is done: dismiss.
    case finished
    /// Stay on the choice, optionally with a note and the Continue button.
    case stay(message: String?, appleHealthPending: Bool)

    static let unchanged = DeviceOnboardingOutcome.stay(message: nil, appleHealthPending: false)
}

/// Everything the flow does besides drawing. The view only calls this, so a
/// mode is one object, not a scattering of checks.
protocol DeviceOnboardingActions {
    func connectWhoop() async -> DeviceOnboardingOutcome
    func connectAppleHealth() async -> DeviceOnboardingOutcome
    /// Connects Garmin with the personal API key the person pasted, then makes
    /// it the main device.
    func connectGarmin(key: String) async -> DeviceOnboardingOutcome
    /// "I’ll do this later".
    func later()
}

extension DeviceOnboardingMode {
    func actions(api: APIClient) -> DeviceOnboardingActions {
        switch self {
        case .live: return LiveDeviceOnboardingActions(api: api)
        case .preview: return PreviewDeviceOnboardingActions()
        #if DEBUG || COACH_LAB
        case .demo: return DemoDeviceOnboardingActions()
        #endif
        }
    }
}

/// Stands in for every real action. It holds no API client and touches no
/// service, the OAuth browser, HealthKit or stored state. It answers as if
/// each step succeeded.
struct PreviewDeviceOnboardingActions: DeviceOnboardingActions {
    func connectWhoop() async -> DeviceOnboardingOutcome { .finished }

    /// Shows the screen a new person sees while Health data is still arriving.
    func connectAppleHealth() async -> DeviceOnboardingOutcome {
        .stay(message: LiveDeviceOnboardingActions.appleHealthPendingMessage, appleHealthPending: true)
    }

    /// Any key is "accepted": nothing is sent.
    func connectGarmin(key: String) async -> DeviceOnboardingOutcome { .finished }

    func later() {}
}

struct LiveDeviceOnboardingActions: DeviceOnboardingActions {
    let api: APIClient

    static let appleHealthPendingMessage = "Health access is set, but no Apple Health data has reached Coach yet. Wear your watch and choose Apple Health as your main device in Settings → Devices once it has."

    func later() { DeviceOnboardingState.skipped = true }

    /// The existing Whoop sign-in (same flow as the Connections card), then
    /// Whoop becomes the main device.
    @MainActor
    func connectWhoop() async -> DeviceOnboardingOutcome {
        do {
            let url = try await WhoopConnectorService(api: api).startIosAuthorizeURL()
            let callback = try await OAuthSession().start(authorizeURL: url, callbackScheme: "coach")
            let status = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "status" }?.value
            if status == "error" {
                return .stay(message: "Whoop didn’t connect. Try again.", appleHealthPending: false)
            }
            NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
            _ = try await DevicesService(api: api).setMain(ConnectedDevice.whoopID)
            return .finished
        } catch OAuthSessionError.canceled {
            // Dismissed the in-app browser: stay on the choice.
            return .unchanged
        } catch OAuthSessionError.failed(let reason) {
            return .stay(message: "Whoop didn’t connect: \(reason)", appleHealthPending: false)
        } catch {
            if APIError.isCancellation(error) { return .unchanged }
            return .stay(message: "Whoop didn’t connect. Try again.", appleHealthPending: false)
        }
    }

    /// Validates the key with Garmin (the connect route), which also runs the
    /// first sync, then Garmin becomes the main device.
    @MainActor
    func connectGarmin(key: String) async -> DeviceOnboardingOutcome {
        let service = DevicesService(api: api)
        do {
            try await service.connectGarmin(key: key)
        } catch {
            if APIError.isCancellation(error) { return .unchanged }
            return .stay(message: DevicesPresentation.garminMessage(for: error), appleHealthPending: false)
        }
        NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
        do {
            _ = try await service.setMain(ConnectedDevice.garminID)
            return .finished
        } catch {
            // The key is saved. Say so, and let the person go on.
            return .stay(message: DevicesPresentation.garminNotMainMessage, appleHealthPending: true)
        }
    }

    @MainActor
    func connectAppleHealth() async -> DeviceOnboardingOutcome {
        do {
            let service = DevicesService(api: api)
            let devices = try await service.connectAppleHealth()
            if devices?.device(ConnectedDevice.appleHealthID)?.connected == true {
                _ = try await service.setMain(ConnectedDevice.appleHealthID)
                return .finished
            }
            return .stay(message: Self.appleHealthPendingMessage, appleHealthPending: true)
        } catch {
            if APIError.isCancellation(error) { return .unchanged }
            return .stay(message: "Couldn’t connect Apple Health. Try again.", appleHealthPending: false)
        }
    }
}

/// "What do you wear?": the first thing a new person sees after signing in
/// (when Multiple devices is on and they have no main device yet). One choice
/// makes that device the main one; "I’ll do this later" leaves it for Today's
/// setup prompt and Settings → Devices.
struct DeviceOnboardingView: View {
    /// Called when the person is done, whether a device is connected or not.
    var onFinish: () -> Void

    private let mode: DeviceOnboardingMode

    init(mode: DeviceOnboardingMode = .live, onFinish: @escaping () -> Void) {
        self.mode = mode
        self.onFinish = onFinish
    }

    @Environment(\.api) private var api

    @State private var working: String?
    @State private var message: String?
    /// Set when Health access was granted but no data has arrived yet.
    @State private var appleHealthPending = false
    /// The Garmin key-entry step is showing instead of the choice.
    @State private var enteringGarminKey = false

    private static let whoop = ConnectedDevice.whoopID
    private static let appleHealth = ConnectedDevice.appleHealthID
    private static let garmin = ConnectedDevice.garminID

    private var actions: DeviceOnboardingActions { mode.actions(api: api) }

    var body: some View {
        ScrollView {
            if enteringGarminKey {
                garminKeyStep
            } else {
                choiceStep
            }
        }
        .background(Theme.Palette.canvas)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("device-onboarding")
    }

    private var garminKeyStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            if mode == .preview {
                Text("Preview — nothing is saved")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.top, 16)
            }
            GarminKeyEntryView(
                submit: { key in await actions.connectGarmin(key: key) },
                backTitle: "Choose a different device",
                onBack: { enteringGarminKey = false },
                onFinish: { onFinish() })
                .padding(.top, mode == .preview ? 8 : 40)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var choiceStep: some View {
        Group {
            VStack(alignment: .leading, spacing: 0) {
                if mode == .preview {
                    Text("Preview — nothing is saved")
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .padding(.top, 16)
                        .accessibilityIdentifier("device-onboarding-preview")
                }
                Text("What do you wear?")
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, mode == .preview ? 16 : 48)
                Text("Pick the device that supplies your sleep, recovery, HRV, resting heart rate and strain. You can add more devices later in Settings. They add workouts.")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.bottom, 32)

                option(id: Self.whoop, title: "Whoop", detail: "Connect your Whoop account.") {
                    await run(Self.whoop) { await actions.connectWhoop() }
                }
                option(id: Self.appleHealth, title: "Apple Watch / Apple Health",
                       detail: "Allow access to Health on this iPhone.") {
                    await run(Self.appleHealth) { await actions.connectAppleHealth() }
                }
                // Garmin takes a pasted key, so choosing it opens the key step.
                option(id: Self.garmin, title: "Garmin",
                       detail: "Connect with your Garmin personal API key.") {
                    message = nil
                    appleHealthPending = false
                    enteringGarminKey = true
                }

                if let message {
                    Text(message)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .accessibilityIdentifier("device-onboarding-message")
                }
                if appleHealthPending {
                    InkCapsule(title: "Continue") { onFinish() }
                        .padding(.top, 20)
                }
                InkLink(title: "I’ll do this later") {
                    actions.later()
                    onFinish()
                }
                .padding(.top, 24)
                .disabled(working != nil)
                .accessibilityIdentifier("device-onboarding-later")
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func option(id: String, title: String, detail: String, action: @escaping () async -> Void) -> some View {
        Button {
            guard working == nil else { return }
            Task { await action() }
        } label: {
            SettingsRow(title: title, detail: detail, value: working == id ? "Connecting…" : nil, chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(working != nil)
        .accessibilityIdentifier("device-option-\(id)")
    }

    @MainActor
    private func run(_ id: String, _ action: () async -> DeviceOnboardingOutcome) async {        working = id
        message = nil
        appleHealthPending = false
        defer { working = nil }
        switch await action() {
        case .finished:
            onFinish()
        case .stay(let note, let pending):
            message = note
            appleHealthPending = pending
        }
    }
}
