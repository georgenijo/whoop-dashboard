import AuthenticationServices
import SwiftUI

struct AuthView: View {
    var onSignedIn: () -> Void
    #if COACH_LAB
    /// Coach Lab only: start the demo without signing in.
    var onDemo: () -> Void = {}
    #endif

    @Environment(\.api) private var api
    @Environment(\.colorScheme) private var colorScheme

    @State private var failure: AuthFailure?
    @State private var isExchanging = false
    /// Apple's token from the last attempt, kept so "Try again" can finish
    /// the sign-in without sending the person through Apple's sheet again.
    @State private var pendingToken: String?

    var body: some View {
        AuthPage {
            AuthIdentity()
        } notice: {
            if let failure {
                AuthFailureNote(failure: failure, retry: retry)
            }
        } action: {
            action
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .measuresFold()
        .background(Theme.Palette.canvas.ignoresSafeArea())
    }

    private var action: some View {
        VStack(alignment: .leading, spacing: 0) {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email]
            } onCompletion: { result in
                handle(result)
            }
            .signInWithAppleButtonStyle(AppleButtonTone.resolve(colorScheme).style)
            // The button keeps the style it was made with, so a new one is
            // made when the appearance changes.
            .id(colorScheme)
            .frame(height: AuthLayout.buttonHeight)
            .clipShape(Capsule())
            .opacity(isExchanging ? 0.5 : 1)
            .disabled(isExchanging)

            // One line is always reserved, so nothing moves when it fills.
            AuthProgressNote(isVisible: isExchanging)
                .frame(height: AuthLayout.progressHeight, alignment: .leading)
                .padding(.top, AuthLayout.progressGap)

            #if COACH_LAB
            InkTextButton("Try the demo", action: onDemo)
                .padding(.top, 8)
                .disabled(isExchanging)
                .accessibilityIdentifier("try-the-demo")
            Text("Walk through setup with fake data. No account needed.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            #endif
        }
    }

    /// Sends Apple's token again after a failure that had nothing to do with it.
    private var retry: (() -> Void)? {
        guard failure?.canRetry == true, let token = pendingToken, !isExchanging else { return nil }
        return { Task { await exchange(identityToken: token) } }
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            pendingToken = nil
            failure = .apple
        case .success(let auth):
            guard
                let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let token = String(data: tokenData, encoding: .utf8)
            else {
                pendingToken = nil
                failure = .apple
                return
            }
            Task { await exchange(identityToken: token) }
        }
    }

    @MainActor
    private func exchange(identityToken: String) async {
        isExchanging = true
        failure = nil
        pendingToken = identityToken
        defer { isExchanging = false }

        do {
            let response: AuthResponse = try await api.post(
                "/api/auth/apple",
                body: [
                    "identity_token": identityToken,
                    "tz": TimeZone.current.identifier,
                ]
            )
            guard KeychainStore.saveSessionToken(response.sessionToken) else {
                failure = .storage
                return
            }
            KeychainStore.saveSessionExpiresAt(response.expiresAt)
            pendingToken = nil
            onSignedIn()
        } catch {
            failure = AuthFailure.exchange(error)
        }
    }

    private struct AuthResponse: Decodable {
        let sessionToken: String
        let expiresAt: Date

        enum CodingKeys: String, CodingKey {
            case sessionToken = "session_token"
            case expiresAt = "expires_at"
        }
    }
}

/// Why a sign-in didn't finish, as the person should hear it: one plain
/// sentence, and whether trying again can work without Apple's sheet.
enum AuthFailure: Equatable {
    /// Apple's own sheet failed, or returned nothing to sign in with.
    case apple
    /// The request never reached Coach.
    case connection
    /// Coach answered with an error, or with something unreadable.
    case server
    /// Coach did not accept Apple's token.
    case rejected
    /// The session could not be saved on this device.
    case storage

    var message: String {
        switch self {
        case .apple: return "Sign in with Apple didn’t finish. Try again."
        case .connection: return "Couldn’t sign you in. Check your connection and try again."
        case .server: return "Couldn’t sign you in. Coach isn’t answering right now, so try again in a minute."
        case .rejected: return "Couldn’t sign you in. Sign in with Apple once more."
        case .storage: return "Couldn’t keep you signed in on this iPhone. Try again."
        }
    }

    /// True when sending the same Apple token again can succeed. A failure of
    /// Apple's sheet, or a token Coach refused, needs a new sign-in instead.
    var canRetry: Bool {
        switch self {
        case .connection, .server, .storage: return true
        case .apple, .rejected: return false
        }
    }

    /// What went wrong while exchanging Apple's token for a session.
    static func exchange(_ error: Error) -> AuthFailure {
        guard let error = error as? APIError else { return .server }
        switch error {
        case .network: return .connection
        case .unauthorized: return .rejected
        case .serverError, .conflict, .decode, .badResponse: return .server
        }
    }
}

/// Which Sign in with Apple button suits the page. Apple's black button has
/// no edge on a dark page, so Dark Mode takes the white one.
enum AppleButtonTone: Equatable {
    case black
    case white

    static func resolve(_ colorScheme: ColorScheme) -> AppleButtonTone {
        colorScheme == .dark ? .white : .black
    }

    var style: SignInWithAppleButton.Style {
        switch self {
        case .black: return .black
        case .white: return .white
        }
    }
}

enum AuthLayout {
    /// The widest the button and the name's sentence get, so neither
    /// stretches across a wide page.
    static let actionWidth: CGFloat = 360
    /// The button, and the progress line reserved under it.
    static let buttonHeight: CGFloat = 50
    static let progressGap: CGFloat = 14
    static let progressHeight: CGFloat = 20
    /// Between a failure's sentence and the button under it.
    static let noticeGap: CGFloat = 16

    /// How much of the page's foot the button and its reserved line take on
    /// a compact width, above the capsule's bottom inset.
    static var actionHeight: CGFloat { buttonHeight + progressGap + progressHeight }
}

/// Where the sign-in page puts its parts. One column on a compact width, with
/// the button pinned where every page's capsule sits. On iPhone Duo's open
/// inner display, the name on the page before the hinge and the button on the
/// page after it, so nothing is centred across the crease.
///
/// A failure's sentence appears above the button and moves nothing: the name
/// and the button stay where they were.
struct AuthPage<Identity: View, Notice: View, Action: View>: View {
    @ViewBuilder var identity: () -> Identity
    @ViewBuilder var notice: () -> Notice
    @ViewBuilder var action: () -> Action

    @Environment(\.paneGeometry) private var pane

    var body: some View {
        if let pane, pane.pose == .landscape, let right = pane.rightPage {
            HStack(alignment: .center, spacing: 0) {
                identity()
                    .frame(width: pane.leftWidth, alignment: .leading)
                    .padding(.leading, pane.leftPage.lowerBound)
                action()
                    .frame(maxWidth: AuthLayout.actionWidth, alignment: .leading)
                    .overlay(alignment: .topLeading) {
                        notice()
                            .alignmentGuide(.top) { $0[.bottom] + AuthLayout.noticeGap }
                    }
                    .frame(width: right.upperBound - right.lowerBound, alignment: .leading)
                    .padding(.leading, right.lowerBound - pane.leftPage.upperBound)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            let inset = pane?.leftPage.lowerBound ?? PaneGeometry.foldedInset
            ZStack(alignment: .bottomLeading) {
                // The name sits a third of the way down the room above the button.
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 24)
                    identity()
                    Spacer(minLength: 24)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, AuthLayout.actionHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: AuthLayout.noticeGap) {
                    notice()
                    action()
                }
                .frame(maxWidth: AuthLayout.actionWidth, alignment: .leading)
            }
            .padding(.horizontal, inset)
            .padding(.bottom, PaneGeometry.capsuleBottomInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// The app's mark, its name and what it is, set the way Today sets a reading:
/// one large rounded figure, then a sentence whose first clause carries it.
private struct AuthIdentity: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.paneGeometry) private var pane

    private static let markSize: CGFloat = 48

    /// The name's size: the hero figure's, a step down where the page is narrow.
    private var nameSize: CGFloat { pane?.pose == .landscape ? 112 : 96 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mark
            Text("Coach")
                .typeRole(.heroFigure(size: nameSize))
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)
            Text("Your recovery, sleep and training.")
                .typeRole(.heroCaption)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Read by a coach every morning.")
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: AuthLayout.actionWidth, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The app icon's "C" on its tile. Light, it is the icon itself; dark, the
    /// tile lifts off the page instead of vanishing into it.
    private var mark: some View {
        Text("C")
            .font(.system(size: Self.markSize * 0.6, weight: .regular))
            .foregroundStyle(colorScheme == .dark ? Theme.Palette.ink : Theme.Palette.buttonInk)
            .frame(width: Self.markSize, height: Self.markSize)
            .background(colorScheme == .dark ? Theme.Palette.ground : Theme.Palette.button,
                        in: RoundedRectangle(cornerRadius: Self.markSize * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// What went wrong, and "Try again" when the same sign-in can be sent again.
private struct AuthFailureNote: View {
    let failure: AuthFailure
    let retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(failure.message)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sign-in-error")
            if let retry {
                InkTextButton("Try again", action: retry)
                    .accessibilityIdentifier("sign-in-retry")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// "Signing you in…" under the button while the session is being made.
private struct AuthProgressNote: View {
    let isVisible: Bool

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Signing you in…")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
        }
        .opacity(isVisible ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signing you in")
        .accessibilityHidden(!isVisible)
    }
}

#Preview {
    AuthView(onSignedIn: {})
}
