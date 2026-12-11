import SwiftUI

/// Why a page could not load, as the person can act on it. Every load error
/// in the app is mapped here once, so a page never writes its own sentence,
/// and none of them carries a status code.
enum LoadFailure: String, Equatable, CaseIterable {
    /// The request never reached Coach.
    case offline
    /// The request was sent and nothing came back in time.
    case timeout
    /// Coach answered with an error, or with something the app could not read.
    case server
    /// Coach has nothing at that address: a deleted workout, a page this
    /// account does not have.
    case notFound
    /// The session ended. The app returns to sign-in on its own; this is what
    /// a page shows until it does.
    case signedOut

    /// `canBeMissing` is false for a page every account has (Today, Plans,
    /// Activity): a "not found" there is Coach's fault, not a missing item.
    init(_ error: Error, canBeMissing: Bool = true) {
        let reason = Self.reason(error)
        self = reason == .notFound && !canBeMissing ? .server : reason
    }

    private static func reason(_ error: Error) -> LoadFailure {
        switch error {
        case APIError.unauthorized:
            return .signedOut
        case APIError.network(let underlying):
            return transport(underlying)
        case APIError.serverError(let status):
            switch status {
            case 404, 410: return .notFound
            case 408, 504: return .timeout
            default: return .server
            }
        case APIError.conflict, APIError.decode, APIError.badResponse:
            return .server
        default:
            return error is URLError ? transport(error) : .server
        }
    }

    /// A request that got no response: it timed out, or it never left.
    private static func transport(_ error: Error) -> LoadFailure {
        (error as? URLError)?.code == .timedOut ? .timeout : .offline
    }

    /// What is missing, in one short sentence. `subject` is what was being
    /// loaded, as it reads after "load": "your recovery history", "your plans".
    func lead(_ subject: String) -> String {
        switch self {
        case .offline, .timeout, .server, .notFound: return "Couldn’t load \(subject)."
        case .signedOut: return "You’ve been signed out."
        }
    }

    /// What to do about it, or, when nothing can be done, why. `missing` is a
    /// page's own sentence for `notFound` ("This workout may have been deleted.").
    func advice(_ subject: String, missing: String? = nil) -> String {
        switch self {
        case .offline: return "Check your connection and try again."
        case .timeout: return "It’s taking too long. \(Self.inAMoment)"
        case .server: return "Coach isn’t answering. \(Self.inAMoment)"
        case .notFound: return missing ?? "It isn’t available on Coach yet."
        case .signedOut: return "Sign in again to see \(subject)."
        }
    }

    /// "in a moment." is bound with no-break spaces, so a narrow column
    /// breaks before it and never leaves "a moment." or "moment." alone on
    /// the last line.
    private static let inAMoment = "Try again in\u{00A0}a\u{00A0}moment."

    /// Both sentences, as VoiceOver speaks them.
    func message(_ subject: String, missing: String? = nil) -> String {
        "\(lead(subject)) \(advice(subject, missing: missing))"
    }

    /// The one quiet line a page that still shows older data carries when a
    /// refresh fails. It is a sentence that is also the link, so it is set in
    /// sentence case, unlike the button's title.
    var refreshLine: String {
        switch self {
        case .offline: return "You’re offline. Try again."
        case .signedOut: return "You’ve been signed out."
        case .timeout, .server, .notFound: return "Couldn’t refresh. Try again."
        }
    }

    /// False when asking again cannot change the answer: the page then shows
    /// no button, and Back is the way out.
    var offersRetry: Bool { self != .notFound }

    /// The one title a retry control carries, everywhere.
    static let retryTitle = "Try Again"
    /// What VoiceOver calls the same control while the retry runs.
    static let retryingTitle = "Trying Again…"
}

/// One retry at a time, and one that can be seen. A retry that fails at once
/// (no connection) would otherwise put the same sentence back before the next
/// frame, as if the button did nothing: so the button stays busy for at least
/// `minimumAttempt`, and a retry that ends with the failure still showing is
/// counted, which the view answers with the error haptic and VoiceOver.
@MainActor
@Observable
final class LoadRetry {
    /// The least time an attempt shows as running. Sign-in uses the same.
    nonisolated static let minimumAttempt: Duration = .milliseconds(600)

    private(set) var isRunning = false
    /// Attempts that have ended. The view that counts them is only still on
    /// screen when the attempt failed.
    private(set) var finished = 0

    nonisolated init() {}

    /// Runs `load` unless one is already running. Returns whether it ran.
    @discardableResult
    func run(minimum: Duration = LoadRetry.minimumAttempt, _ load: () async -> Void) async -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        let started = ContinuousClock.now
        await load()
        try? await Task.sleep(until: started + minimum, clock: .continuous)
        isRunning = false
        finished += 1
        return true
    }
}

/// A failed load: what is missing and what to do, then the one way to try
/// again. The sentence is set like a hero caption (a semibold first clause, a
/// quiet second line) and the control is the page's ink capsule, since on a
/// page with nothing else on it trying again is the primary action.
///
/// The view owns the retry: `retry` is awaited while the capsule shows a
/// spinner and takes no taps, so the page must keep showing this view
/// until `retry` returns (never swap it for a loading page in between).
///
/// It is 356 pt wide at most, the hero caption's measure, so it stays on the
/// leading page of iPhone Duo's open display. Place it where the page's hero
/// would start, or use `LoadFailurePage` for a whole page.
struct LoadFailureView: View {
    let failure: LoadFailure
    /// What was being loaded, as it reads after "load": "your plans".
    let subject: String
    /// The page's own sentence when the thing does not exist.
    var missing: String?
    let retry: () async -> Void

    @State private var attempt = LoadRetry()
    @State private var announced = false

    /// The hero caption's measure.
    static let maxWidth: CGFloat = 356

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            HeroCaptionView(lead: failure.lead(subject), quiet: failure.advice(subject, missing: missing))
                .accessibilityIdentifier("load-failure-message")
            if failure.offersRetry {
                InkCapsule(title: LoadFailure.retryTitle,
                           busyTitle: attempt.isRunning ? LoadFailure.retryingTitle : nil) {
                    Task { await attempt.run(retry) }
                }
                .accessibilityIdentifier("load-failure-retry")
            }
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .sensoryFeedback(.error, trigger: attempt.finished)
        // The page changed under VoiceOver without moving its focus, so the
        // sentence is spoken: once when the failure first shows (not each time
        // its tab comes back), and again each time a retry fails.
        .onAppear {
            guard !announced else { return }
            announced = true
            announce()
        }
        .onChange(of: attempt.finished) { announce() }
    }

    private var message: String { failure.message(subject, missing: missing) }

    private func announce() {
        AccessibilityNotification.Announcement(message).post()
    }
}

/// A whole page that failed to load: the page's own title where it always
/// sits, then `LoadFailureView` 24 pt under the title block's last line,
/// whatever that line is (a bare title, Today's date, a history page's lens).
/// It scrolls when large text makes it taller than the display, and never
/// crosses the fold.
struct LoadFailurePage<Accessory: View>: View {
    /// The page's title. A pushed page whose title comes with its data (a
    /// workout's sport) names what it is instead: "Workout".
    let title: String
    /// The line under the title, when the page has one (Today's date).
    var subtitle: String?
    let failure: LoadFailure
    let subject: String
    /// The page's own sentence when the thing does not exist.
    var missing: String?
    let pane: PaneGeometry
    /// Room the title leaves at its trailing end for controls drawn in its row
    /// (Today's day capsule); the title scales down to stay clear of them.
    var titleReserve: CGFloat = 0
    let retry: () async -> Void
    /// What sits under the title on the loaded page and still works without
    /// its data (a history page's range lens).
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        ScrollView {
            column
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("load-failure-page")
    }

    /// The page without its scroll view.
    var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitleView(title: title, subtitle: subtitle, trailingReserve: titleReserve, accessory: accessory)
            LoadFailureView(failure: failure, subject: subject, missing: missing, retry: retry)
                .padding(.top, Theme.Spacing.xl)
        }
        .frame(width: pane.leftWidth, alignment: .leading)
        .padding(.leading, pane.leadingEdge)
        .padding(.top, titleTop)
        .padding(.bottom, PaneGeometry.capsuleBottomInset + pane.bottomBar)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Where the loaded page draws its title, so the title does not move when
    /// a retry succeeds: the short folded display starts no lower than 20,
    /// and under a phone's top bar, where the tab's buttons are centred on
    /// the title, 4 pt under it as every page does.
    private var titleTop: CGFloat {
        pane.titleTop(compact: pane.pose == .folded && pane.size.height < 700)
    }
}

extension LoadFailurePage where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, failure: LoadFailure, subject: String, missing: String? = nil,
         pane: PaneGeometry, titleReserve: CGFloat = 0, retry: @escaping () async -> Void) {
        self.init(title: title, subtitle: subtitle, failure: failure, subject: subject, missing: missing, pane: pane,
                  titleReserve: titleReserve, retry: retry) {
            EmptyView()
        }
    }
}
