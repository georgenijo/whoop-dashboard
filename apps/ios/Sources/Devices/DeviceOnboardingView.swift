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
    @Environment(\.horizontalSizeClass) private var sizeClass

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
        // A stack inside the cover, so the Garmin step is a pushed page and
        // leaving it is the system's Back (on iPhone Duo, on the side rail).
        NavigationStack {
            // On a phone the first step has nothing to go back to, so its bar
            // is hidden and the close button is drawn in the title's row.
            page(title: "What do you wear?", isFirstStep: true,
                 top: CoverClosePlacement.firstStepTop(inTitleRow: CoverClosePlacement.inTitleRow(sizeClass: sizeClass))) { choiceStep }
                .navigationDestination(isPresented: $enteringGarminKey) {
                    page(title: "Garmin", isFirstStep: false, top: DevicePagesLayout.pushedStepTop) { garminKeyStep }
                }
        }
        .tint(Theme.Palette.ink)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("device-onboarding")
    }

    /// One step: a scrolling page that measures the hinge and draws its own title.
    private func page<Content: View>(title: String, isFirstStep: Bool, top: CGFloat,
                                     @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if mode == .preview {
                    Text("Preview. Nothing is saved.")
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .padding(.bottom, 12)
                        .devicePageEdge()
                        .accessibilityIdentifier("device-onboarding-preview")
                }
                content()
            }
            .padding(.top, top)
            .padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .coverClose(isFirstStep: isFirstStep, identifier: "device-onboarding-close",
                    disabled: working != nil, action: leave)
        .measuresFold()
        .background(Theme.Palette.canvas)
        .modifier(PageDrawnTitle(title: title))
    }

    /// Leaves for now: the close button and "I’ll do this later" do the same.
    private func leave() {
        actions.later()
        onFinish()
    }

    private var garminKeyStep: some View {
        GarminKeyEntryView(
            submit: { key in await actions.connectGarmin(key: key) },
            onFinish: { onFinish() })
    }

    private var choiceStep: some View {
        DevicePages {
            VStack(alignment: .leading, spacing: 0) {
                Text("What do you wear?")
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Pick the device that supplies your sleep, recovery, HRV, resting heart rate and strain. You can add more devices later in Settings.")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                option(id: Self.whoop, title: "Whoop", detail: "Connect your Whoop account.") {
                    await run(Self.whoop) { await actions.connectWhoop() }
                }
                option(id: Self.appleHealth, title: "Apple Watch",
                       detail: "Allow access to Apple Health on this iPhone.") {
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
                InkLink(title: "I’ll do this later", chevron: false, action: leave)
                .padding(.top, 20)
                .disabled(working != nil)
                .accessibilityIdentifier("device-onboarding-later")
            }
        }
    }

    private func option(id: String, title: String, detail: String, action: @escaping () async -> Void) -> some View {
        Button {
            guard working == nil else { return }
            Task { await action() }
        } label: {
            DeviceChoiceRow(title: title, detail: detail, isConnecting: working == id)
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(working != nil)
        .accessibilityIdentifier("device-option-\(id)")
    }

    @MainActor
    private func run(_ id: String, _ action: () async -> DeviceOnboardingOutcome) async {
        working = id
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

/// One choice on a setup step (a device, Fuel's goal): its name, what choosing
/// it does, and a chevron, because every choice goes on to a next step. The
/// text starts on the page's text edge, level with the headline above it.
struct DeviceChoiceRow: View {
    let title: String
    let detail: String
    let isConnecting: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text(detail)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isConnecting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Connecting")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: DevicePagesLayout.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The geometry of a device setup step.
enum DevicePagesLayout {
    /// Above the first step's title, where no bar is shown.
    static let firstStepTop: CGFloat = 40
    /// Above a pushed step's title, under the bar that holds Back.
    static let pushedStepTop: CGFloat = 8
    /// Between the head and the choices when they stack.
    static let stackedGap: CGFloat = 24
    /// A choice row, tall enough for its two lines and a 44 pt target.
    static let rowHeight: CGFloat = 64
    /// A readable measure where the page is wide and has no hinge.
    static let readableWidth: CGFloat = 560

    /// The leading text edge of a step in this pane.
    static func leading(_ pane: PaneGeometry?) -> CGFloat {
        pane?.leftPage.lowerBound ?? PaneGeometry.foldedInset
    }

    /// The two pages of a step, in the scroll view's coordinates: the head
    /// before the hinge and the detail after it. Nil for one column.
    static func pages(_ pane: PaneGeometry?) -> (head: ClosedRange<CGFloat>, detail: ClosedRange<CGFloat>)? {
        guard let pane, pane.pose == .landscape, let right = pane.rightPage else { return nil }
        return (pane.leftPage, right)
    }
}

/// A setup step as two pages. On iPhone Duo's open inner display the head
/// (what the step asks) sits on the page before the hinge and the detail (the
/// choices, or the field) on the page after it, so nothing crosses the crease.
/// On a compact width they stack on the pane's text edge. VoiceOver reads the
/// head to its end before the detail in both.
///
/// Place it in a scroll view that carries `measuresFold()`.
struct DevicePages<Head: View, Detail: View>: View {
    @ViewBuilder var head: () -> Head
    @ViewBuilder var detail: () -> Detail

    @Environment(\.paneGeometry) private var pane

    var body: some View {
        if let pages = DevicePagesLayout.pages(pane) {
            // The two pages share their first line: the first choice (or the
            // field) sits on the title's baseline.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                head()
                    .readAsOnePage(first: true)
                    .frame(width: pages.head.upperBound - pages.head.lowerBound, alignment: .leading)
                    .padding(.leading, pages.head.lowerBound)
                detail()
                    .readAsOnePage(first: false)
                    .frame(width: pages.detail.upperBound - pages.detail.lowerBound, alignment: .leading)
                    .padding(.leading, pages.detail.lowerBound - pages.head.upperBound)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: DevicePagesLayout.stackedGap) {
                head()
                detail()
            }
            .frame(maxWidth: DevicePagesLayout.readableWidth, alignment: .leading)
            .devicePageEdge()
        }
    }
}

private struct DevicePageEdge: ViewModifier {
    @Environment(\.paneGeometry) private var pane

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, DevicePagesLayout.leading(pane))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Starts this view on the setup step's leading text edge.
    func devicePageEdge() -> some View {
        modifier(DevicePageEdge())
    }
}
