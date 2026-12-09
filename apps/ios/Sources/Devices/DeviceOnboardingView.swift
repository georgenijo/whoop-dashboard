import SwiftUI

/// "What do you wear?": the first thing a new person sees after signing in
/// (when Multiple devices is on and they have no main device yet). One choice
/// makes that device the main one; "I’ll do this later" leaves it for Today's
/// setup prompt and Settings → Devices.
struct DeviceOnboardingView: View {
    /// Called when the person is done, whether a device is connected or not.
    var onFinish: () -> Void

    @Environment(\.api) private var api

    @State private var working: String?
    @State private var message: String?
    /// Set when Health access was granted but no data has arrived yet.
    @State private var appleHealthPending = false

    private static let whoop = ConnectedDevice.whoopID
    private static let appleHealth = ConnectedDevice.appleHealthID

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("What do you wear?")
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 48)
                Text("Pick the device that supplies your sleep, recovery, HRV, resting heart rate and strain. You can add more devices later in Settings. They add workouts.")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.bottom, 32)

                option(id: Self.whoop, title: "Whoop", detail: "Connect your Whoop account.") {
                    await connectWhoop()
                }
                option(id: Self.appleHealth, title: "Apple Watch / Apple Health",
                       detail: "Allow access to Health on this iPhone.") {
                    await connectAppleHealth()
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
                    DeviceOnboardingState.skipped = true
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
        .background(Theme.Palette.canvas)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("device-onboarding")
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

    // MARK: Whoop

    /// The existing Whoop sign-in (same flow as the Connections card), then
    /// Whoop becomes the main device.
    @MainActor
    private func connectWhoop() async {
        working = Self.whoop
        message = nil
        appleHealthPending = false
        defer { working = nil }
        do {
            let url = try await WhoopConnectorService(api: api).startIosAuthorizeURL()
            let callback = try await OAuthSession().start(authorizeURL: url, callbackScheme: "coach")
            let status = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "status" }?.value
            if status == "error" {
                message = "Whoop didn’t connect. Try again."
                return
            }
            NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
            try await finish(with: Self.whoop)
        } catch OAuthSessionError.canceled {
            // Dismissed the in-app browser: stay on the choice.
        } catch OAuthSessionError.failed(let reason) {
            message = "Whoop didn’t connect: \(reason)"
        } catch {
            if APIError.isCancellation(error) { return }
            message = "Whoop didn’t connect. Try again."
        }
    }

    // MARK: Apple Health

    @MainActor
    private func connectAppleHealth() async {
        working = Self.appleHealth
        message = nil
        appleHealthPending = false
        defer { working = nil }
        do {
            let service = DevicesService(api: api)
            let devices = try await service.connectAppleHealth()
            if devices?.device(Self.appleHealth)?.connected == true {
                try await finish(with: Self.appleHealth)
            } else {
                appleHealthPending = true
                message = "Health access is set, but no Apple Health data has reached Coach yet. Wear your watch and choose Apple Health as your main device in Settings → Devices once it has."
            }
        } catch {
            if APIError.isCancellation(error) { return }
            message = "Couldn’t connect Apple Health. Try again."
        }
    }

    @MainActor
    private func finish(with id: String) async throws {
        _ = try await DevicesService(api: api).setMain(id)
        onFinish()
    }
}
