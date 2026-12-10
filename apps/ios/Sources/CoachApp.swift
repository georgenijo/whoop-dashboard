import SwiftUI

enum DebugSession {
    /// Reads a DEBUG override from the launch environment
    /// (`SIMCTL_CHILD_<KEY>=…`) or, failing that, from a `-<KEY> <value>`
    /// launch argument, which iOS exposes through UserDefaults' argument
    /// domain. Launch-argument support lets device harnesses that only
    /// forward arguments drive the same bypass.
    private static func override(_ key: String) -> String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment[key]
            ?? UserDefaults.standard.string(forKey: key)
        guard let value, !value.isEmpty else { return nil }
        return value
        #else
        return nil
        #endif
    }

    static var token: String? {
        #if DEBUG
        guard
            let token = override("COACH_DEBUG_TOKEN")
        else {
            return nil
        }
        return token
        #else
        return nil
        #endif
    }

    static var isActive: Bool { token != nil }

    /// Local-test override for the API host: launch with
    /// SIMCTL_CHILD_COACH_API_BASE=http://localhost:3001 (or the
    /// `-COACH_API_BASE` launch argument) to point a simulator
    /// build at a local dev server. DEBUG-only; release builds always use prod.
    static var apiBase: URL? {
        #if DEBUG
        guard
            let raw = override("COACH_API_BASE"),
            let url = URL(string: raw),
            url.scheme != nil
        else {
            return nil
        }
        return url
        #else
        return nil
        #endif
    }
}

@main
struct CoachApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @Environment(\.scenePhase) private var scenePhase

    @State private var isSignedIn: Bool = {
        #if DEBUG
        // Local-test bypass: launch with SIMCTL_CHILD_COACH_DEBUG_TOKEN=<jwt> to
        // skip Sign in with Apple in the simulator. DEBUG-only; never shipped.
        if let dbg = DebugSession.token {
            // A fixture run is offline and leaves the Keychain alone: its
            // token is a placeholder and must not replace a real session.
            if UIFixtures.isOn { return true }
            _ = KeychainStore.saveSessionToken(dbg)
            _ = KeychainStore.saveSessionExpiresAt(Date().addingTimeInterval(60 * 60 * 24 * 30))
            return true
        }
        // Fixtures without a token open on sign-in, whatever session another
        // run left in the Keychain. (This used to hold only because a live
        // request was refused and signed the run out.)
        if UIFixtures.isOn { return false }
        #endif
        guard
            KeychainStore.loadSessionToken() != nil,
            let expiresAt = KeychainStore.loadSessionExpiresAt(),
            expiresAt > .now
        else {
            KeychainStore.deleteSessionToken()
            return false
        }
        return true
    }()

    /// Production, or the in-process fixtures: `-COACH_UI_FIXTURES 1` (UI
    /// tests, DEBUG) and Coach Lab's demo. Replaced when the demo starts or ends.
    @State private var api: APIClient = CoachApp.makeAPI()
    private let isDebugSession = DebugSession.isActive
    #if DEBUG || COACH_LAB
    /// Coach Lab's demo is running: fake data, no sign-in, nothing real.
    @State private var isDemo = false
    #endif
    @State private var chatInFlight = ChatInFlightStore()
    @State private var wasBackgrounded = false

    private static func makeAPI() -> APIClient {
        #if DEBUG || COACH_LAB
        // Fixtures answer in-process when on; otherwise `session` is the shared one.
        UIFixtures.sealNetwork()
        return APIClient(session: UIFixtures.session)
        #else
        return APIClient()
        #endif
    }

    /// Whether this run talks to the real device services (HealthKit, push):
    /// not a Debug token session and not Coach Lab's demo.
    private var usesDeviceServices: Bool {
        #if DEBUG || COACH_LAB
        if isDemo { return false }
        #endif
        return !isDebugSession
    }

    init() {
        NSSetUncaughtExceptionHandler { exception in
            ClientLogger.shared.error(
                "uncaught: \(exception.name.rawValue)",
                details: [
                    "name": exception.name.rawValue,
                    "reason": exception.reason ?? "",
                    "stack": exception.callStackSymbols.joined(separator: "\n"),
                ]
            )
        }
    }

    var body: some Scene {
        WindowGroup {
            content
                .canvasBackground()
                .tracksTypeDensity()
                .environment(\.api, api)
                .environment(\.chatInFlight, chatInFlight)
                .onReceive(NotificationCenter.default.publisher(for: .apiUnauthorized)) { _ in
                    signOut()
                }
                .onAppear {
                    // Browser-mirrored simulators cannot render or control
                    // Apple's secure permission sheets reliably. A Debug
                    // session uses production-backed data and deliberately
                    // skips device-only bootstrap prompts.
                    if isSignedIn && usesDeviceServices {
                        PushService.shared.requestAuthorizationIfNeeded()
                        Task { await HealthKitService.shared.bootstrap() }
                    }
                    if isSignedIn { prefetchCoachModels() }
                    #if COACH_LAB
                    // `-COACH_DEMO 1` opens straight into the demo (screenshots, checks).
                    if !isSignedIn, UserDefaults.standard.string(forKey: "COACH_DEMO") == "1" { startDemo() }
                    #endif
                }
                #if DEBUG || COACH_LAB
                .onReceive(NotificationCenter.default.publisher(for: .coachDemoExit)) { _ in
                    signOut()
                }
                #endif
                .onChange(of: isSignedIn) { _, signedIn in
                    if signedIn { prefetchCoachModels() }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        ClientLogger.shared.lifecycle("foreground")
                        if wasBackgrounded {
                            wasBackgrounded = false
                            let store = chatInFlight
                            let client = api
                            Task { await Self.reconcileInFlight(store: store, api: client) }
                            if isSignedIn && usesDeviceServices {
                                Task { await HealthKitService.shared.sync() }
                            }
                            if isSignedIn { prefetchCoachModels() }
                        }
                    case .background:
                        wasBackgrounded = true
                        ClientLogger.shared.lifecycle("background")
                    default:
                        break
                    }
                }
        }
        .commands { KeyboardCommands() }
    }

    /// Warm the Coach model list before anyone opens the picker, so it shows
    /// at once instead of waiting on the provider catalogs.
    private func prefetchCoachModels() {
        let client = api
        Task { @MainActor in
            guard isSignedIn else { return }
            await CoachModelStore.shared.load(api: client, maxAge: 300)
        }
    }

    private func signOut() {
        guard isSignedIn else { return }
        CoachModelStore.shared.reset()
        CoachProfile.firstName = nil
        InstructionsDraft.forgetAccount()
        chatInFlight.inFlight.removeAll()
        ChatHandoff.shared.clear()
        #if DEBUG || COACH_LAB
        if isDemo {
            // Leaving the demo forgets it: the fake account and its devices go,
            // and the real API client comes back.
            DemoSession.end()
            isDemo = false
            api = Self.makeAPI()
        }
        #endif
        isSignedIn = false
    }

    #if COACH_LAB
    /// "Try the demo": a brand-new fake account, answered in-process.
    private func startDemo() {
        guard DemoSession.start() else { return }
        InstructionsDraft.forgetAccount()
        isDemo = true
        api = Self.makeAPI()
        isSignedIn = true
    }
    #endif

    @ViewBuilder
    private var content: some View {
        if isSignedIn {
            RootView(onSignOut: signOut)
                #if DEBUG || COACH_LAB
                .overlay(alignment: .top) { if isDemo { DemoBadge() } }
                #endif
        } else {
            authView
        }
    }

    private var authView: AuthView {
        let signedIn = {
            isSignedIn = true
            ClientLogger.shared.lifecycle("signin")
            if !isDebugSession {
                PushService.shared.requestAuthorizationIfNeeded()
                Task { await HealthKitService.shared.bootstrap() }
            }
        }
        #if COACH_LAB
        return AuthView(onSignedIn: signedIn, onDemo: startDemo)
        #else
        return AuthView(onSignedIn: signedIn)
        #endif
    }

    /// On foreground, reconcile every thread left mid-turn by a backgrounded or
    /// dropped send. A turn is terminal once the server has persisted a user
    /// message and a following assistant reply beyond that turn's local
    /// baseline; only then do we clear the in-flight marker and tell any live
    /// ChatView to refresh. Threads still running server-side stay marked and
    /// are retried on the next foreground, so a reply that lands while we were
    /// backgrounded is never lost. Owned here at app scope so recovery works
    /// regardless of which screen is mounted.
    @MainActor
    private static func reconcileInFlight(store: ChatInFlightStore, api: APIClient) async {
        let turns = store.inFlight
        for (id, turn) in turns {
            do {
                let detail = try await ChatService(api: api).threadDetail(id: id)
                if ChatRecovery.hasNewAssistantReply(
                    detail.messages,
                    afterMessageId: turn.baselineMessageId
                ) {
                    // The marker may have been resolved, or replaced by a newer
                    // turn, while the fetch ran; only clear the one we checked.
                    guard store.inFlight[id]?.id == turn.id else { continue }
                    store.inFlight.removeValue(forKey: id)
                    NotificationCenter.default.post(name: .chatThreadNeedsRefresh, object: id)
                }
                // Else: turn still running server-side. Keep the marker; the
                // next foreground retries.
            } catch {
                // Transient (offline / 5xx). Keep the marker; retry next foreground.
            }
        }
    }
}
