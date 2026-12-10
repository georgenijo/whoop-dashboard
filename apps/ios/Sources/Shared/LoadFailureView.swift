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

    init(_ error: Error) {
        switch error {
        case APIError.unauthorized:
            self = .signedOut
        case APIError.network(let underlying):
            self = Self.transport(underlying)
        case APIError.serverError(let status):
            switch status {
            case 404, 410: self = .notFound
            case 408, 504: self = .timeout
            default: self = .server
            }
        case APIError.conflict, APIError.decode, APIError.badResponse:
            self = .server
        default:
            self = error is URLError ? Self.transport(error) : .server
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
        case .offline, .timeout, .server: return "Couldn’t load \(subject)."
        case .notFound: return "Couldn’t find \(subject)."
        case .signedOut: return "You’ve been signed out."
        }
    }

    /// What to do about it.
    func advice(_ subject: String) -> String {
        switch self {
        case .offline: return "Check your connection and try again."
        case .timeout: return "It’s taking too long. Try again in a moment."
        case .server: return "Something went wrong on Coach’s end. Try again in a moment."
        case .notFound: return "It isn’t available right now. Try again in a moment."
        case .signedOut: return "Sign in again to see \(subject)."
        }
    }

    /// Both sentences, as VoiceOver speaks them.
    func message(_ subject: String) -> String {
        "\(lead(subject)) \(advice(subject))"
    }

    /// The one title a retry control carries, everywhere.
    static let retryTitle = "Try Again"
}

/// A failed load: what is missing and what to do, then the one way to try
/// again. The sentence is set like a hero caption (a semibold first clause, a
/// quiet second line) and the control is the page's ink capsule, since on a
/// page with nothing else on it trying again is the primary action.
///
/// It is 356 pt wide at most, the hero caption's measure, so it stays on the
/// leading page of iPhone Duo's open display. Place it where the page's hero
/// would start, or use `LoadFailurePage` for a whole page.
struct LoadFailureView: View {
    let failure: LoadFailure
    /// What was being loaded, as it reads after "load": "your plans".
    let subject: String
    let retry: () -> Void

    /// The hero caption's measure.
    static let maxWidth: CGFloat = 356

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            HeroCaptionView(lead: failure.lead(subject), quiet: failure.advice(subject))
                .accessibilityIdentifier("load-failure-message")
            InkCapsule(title: LoadFailure.retryTitle, action: retry)
                .accessibilityIdentifier("load-failure-retry")
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        // The page changed under VoiceOver without moving its focus, so the
        // sentence is spoken, again each time a retry fails.
        .onAppear { AccessibilityNotification.Announcement(failure.message(subject)).post() }
    }
}

/// A whole page that failed to load: the page's own title where it always
/// sits, then `LoadFailureView` on the leading page. It scrolls when large
/// text makes it taller than the display, and never crosses the fold.
struct LoadFailurePage<Accessory: View>: View {
    /// The page's title, or nil on a pushed page that has none (a workout).
    var title: String?
    /// The line under the title, when the page has one (Today's date).
    var subtitle: String?
    let failure: LoadFailure
    let subject: String
    let pane: PaneGeometry
    let retry: () -> Void
    /// What sits under the title on the loaded page and still works without
    /// its data (a history page's range lens).
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    PageTitleView(title: title, subtitle: subtitle, accessory: accessory)
                        .frame(minHeight: pane.titleBlockHeight, alignment: .topLeading)
                } else {
                    Color.clear.frame(height: pane.titleBlockHeight)
                }
                LoadFailureView(failure: failure, subject: subject, retry: retry)
                    .padding(.top, Theme.Spacing.xl)
            }
            .frame(width: pane.leftWidth, alignment: .leading)
            .padding(.leading, pane.leadingEdge)
            .padding(.top, titleTop)
            .padding(.bottom, PaneGeometry.capsuleBottomInset + pane.bottomBar)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("load-failure-page")
    }

    /// Where the loaded page draws its title, so the title does not move when
    /// a retry succeeds: the short folded display starts 2 pt higher.
    private var titleTop: CGFloat {
        pane.pose == .folded && pane.size.height < 700 ? 20 : pane.titleTop
    }
}

extension LoadFailurePage where Accessory == EmptyView {
    init(title: String?, subtitle: String? = nil, failure: LoadFailure, subject: String, pane: PaneGeometry,
         retry: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, failure: failure, subject: subject, pane: pane, retry: retry) {
            EmptyView()
        }
    }
}
