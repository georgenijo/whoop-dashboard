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

    @State private var failure: AuthFailure? = AuthView.fixtureFailure
    @State private var isExchanging = false
    /// Counts failed attempts, so each one is felt, including a second
    /// failure that reads the same as the first.
    @State private var failedAttempts = 0
    /// Apple's token from the last attempt, kept so the button can finish the
    /// sign-in without sending the person through Apple's sheet again.
    @State private var pendingToken: String? = AuthView.fixtureFailure?.canRetry == true ? "fixture" : nil

    /// With UI fixtures on, the page can open on a failure, which Apple's
    /// sheet never produces in a simulator.
    private static var fixtureFailure: AuthFailure? {
        #if DEBUG
        UIFixtures.signInFailure
        #else
        nil
        #endif
    }

    var body: some View {
        AuthPage {
            AuthIdentity()
        } notice: {
            if let failure {
                AuthFailureNote(failure: failure)
            }
        } action: {
            action
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .measuresFold()
        .background(Theme.Palette.canvas.ignoresSafeArea())
        // The sentence appears away from where VoiceOver is, so it is spoken.
        .onChange(of: failure) { _, failure in
            guard let failure else { return }
            AccessibilityNotification.Announcement(failure.message).post()
        }
        .sensoryFeedback(.error, trigger: failedAttempts)
    }

    private var action: some View {
        VStack(alignment: .leading, spacing: 0) {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email, .fullName]
            } onCompletion: { result in
                handle(result)
            }
            .signInWithAppleButtonStyle(AppleButtonTone.resolve(colorScheme).style)
            // The button keeps the style it was made with, so a new one is
            // made when the appearance changes.
            .id(colorScheme)
            .frame(height: AuthLayout.buttonHeight)
            .clipShape(Capsule())
            .modifier(PendingSignIn(retry: retry))
            .alignmentGuide(.authActionLine) { $0[VerticalAlignment.center] }
            .opacity(isExchanging ? 0.5 : 1)
            .disabled(isExchanging)

            // One line is always reserved, so nothing moves when it fills.
            Color.clear
                .frame(height: AuthLayout.progressHeight)
                .overlay(alignment: .leading) { AuthProgressNote(isVisible: isExchanging) }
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
            fail(.apple)
        case .success(let auth):
            guard
                let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let token = String(data: tokenData, encoding: .utf8)
            else {
                fail(.apple)
                return
            }
            // Apple gives the name only on the first authorization.
            if let name = credential.fullName?.givenName { CoachProfile.firstName = name }
            Task { await exchange(identityToken: token) }
        }
    }

    @MainActor
    private func exchange(identityToken: String) async {
        isExchanging = true
        failure = nil
        pendingToken = identityToken
        defer { isExchanging = false }
        let started = ContinuousClock.now

        do {
            let response: AuthResponse = try await api.post(
                "/api/auth/apple",
                body: [
                    "identity_token": identityToken,
                    "tz": TimeZone.current.identifier,
                ]
            )
            guard KeychainStore.saveSessionToken(response.sessionToken) else {
                await fail(.storage, attemptStarted: started)
                return
            }
            KeychainStore.saveSessionExpiresAt(response.expiresAt)
            pendingToken = nil
            onSignedIn()
        } catch {
            await fail(AuthFailure.exchange(error), attemptStarted: started)
        }
    }

    /// Apple's sheet failed: there is no token to send again.
    private func fail(_ failure: AuthFailure) {
        pendingToken = nil
        self.failure = failure
        failedAttempts += 1
    }

    /// An attempt that fails at once (no connection) still shows "Signing you
    /// in…" long enough to be seen, so trying again visibly did something
    /// before the same sentence comes back.
    @MainActor
    private func fail(_ failure: AuthFailure, attemptStarted: ContinuousClock.Instant) async {
        try? await Task.sleep(until: attemptStarted + AuthLayout.minimumAttempt, clock: .continuous)
        self.failure = failure
        failedAttempts += 1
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
enum AuthFailure: String, Equatable {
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

    /// What happened, the semibold first sentence.
    var lead: String {
        switch self {
        case .apple: return "Sign in with Apple didn’t finish."
        case .connection, .server, .rejected: return "Couldn’t sign you in."
        case .storage: return "Couldn’t save your sign-in on this iPhone."
        }
    }

    /// What to do, the quiet line under it. The same words a failed load uses
    /// for the same reason (`LoadFailure.advice`).
    var advice: String {
        switch self {
        case .apple: return "Try again."
        case .connection: return LoadFailure.offline.advice("")
        case .server: return LoadFailure.server.advice("")
        case .rejected: return "Sign in with Apple once more."
        case .storage: return "Sign in again."
        }
    }

    /// Both sentences, as VoiceOver speaks them.
    var message: String { "\(lead) \(advice)" }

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
    /// Between a failure's sentence and the button under it, in both poses.
    static let noticeGap: CGFloat = 16
    /// The least time "Signing you in…" shows before a failure replaces it.
    static let minimumAttempt: Duration = LoadRetry.minimumAttempt

    /// The name's size, the same folded and open: the inner display gives the
    /// name more room, not more size.
    static let nameSize: CGFloat = 96
    /// Who does the reading: Coach is software, and the page says so.
    static let promise = "Your recovery, sleep and training."
    static let tagline = "Explained every morning by your AI coach."
    /// How far a rounded capital's curve sits inside its own left edge, as a
    /// share of the type size. The name is pulled back by this much so its
    /// "C" starts on the text edge the lines under it start on.
    static let nameSideBearing: CGFloat = 0.042
    /// A capital's height as a share of the type size.
    static let nameCapHeight: CGFloat = 0.71
    /// The least room above the name, and between it and what follows.
    static let minimumGap: CGFloat = 24

    /// Where the compact page's three parts sit, from the top of the page.
    struct Column: Equatable {
        var identityY: CGFloat
        var noticeY: CGFloat
        var actionY: CGFloat
        /// The page's height: the viewport, or more when the parts need it,
        /// and then the page scrolls.
        var height: CGFloat
    }

    /// The compact page. The button sits at the foot and a failure's sentence
    /// directly above it. The name sits a third of the way down the room above
    /// the button, and gives way only when the sentence needs its place. When
    /// everything cannot fit (large text on a short page) the parts stack with
    /// `minimumGap` between them and the page grows past the viewport, so
    /// nothing is ever drawn over anything else.
    static func column(viewport: CGFloat, identity: CGFloat, notice: CGFloat, action: CGFloat) -> Column {
        let noticeBlock = notice > 0 ? notice + noticeGap : 0
        let height = max(viewport, minimumGap + identity + minimumGap + noticeBlock + action)
        let actionY = height - action
        let noticeY = actionY - noticeBlock
        let resting = (viewport - action - identity) / 3
        let identityY = max(minimumGap, min(resting, noticeY - minimumGap - identity))
        return Column(identityY: identityY, noticeY: noticeY, actionY: actionY, height: height)
    }
}

extension AuthLayout {
    /// A page's reach above and below the line the open pose's pages share.
    struct Extent: Equatable {
        var above: CGFloat
        var below: CGFloat
    }

    /// Where the open inner display's parts sit, from the top of the page.
    struct Spread: Equatable {
        /// The shared line: the middle of the name's capitals and of the button.
        var lineY: CGFloat
        /// The top of a failure's sentence, above the button.
        var noticeY: CGFloat
        var height: CGFloat
    }

    /// The open inner display. The name is centred on its page and the button
    /// sits level with it; a failure's sentence goes directly above the
    /// button, where it is on the compact page, and moves nothing where there
    /// is room. When a page is taller than the display (large text) the line
    /// moves down far enough to keep the sentence `minimumGap` from the top,
    /// then the page grows and scrolls, so nothing leaves the display.
    static func spread(viewport: CGFloat, identity: Extent, action: Extent, notice: CGFloat) -> Spread {
        let noticeBlock = notice > 0 ? notice + noticeGap : 0
        let above = max(identity.above, action.above + noticeBlock)
        let below = max(identity.below, action.below)
        let height = max(viewport, minimumGap + above + below + minimumGap)
        let resting = (viewport - identity.above - identity.below) / 2 + identity.above
        let lineY = max(minimumGap + above, min(resting, height - minimumGap - below))
        return Spread(lineY: lineY, noticeY: lineY - action.above - noticeBlock, height: height)
    }
}

extension VerticalAlignment {
    private enum AuthActionLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// On the open inner display, the line the two pages share: the middle of
    /// the name's capitals, and the middle of the button.
    static let authActionLine = VerticalAlignment(AuthActionLine.self)
}

/// The compact page's column, placed by `AuthLayout.column`. Its subviews are
/// the identity, the notice (an empty view when there is none) and the action.
private struct AuthColumn: Layout {
    /// The visible height the column fills when its parts fit.
    var viewport: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: column(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let column = column(subviews, width: bounds.width)
        let part = ProposedViewSize(width: min(bounds.width, AuthLayout.actionWidth), height: nil)
        for (subview, y) in zip(subviews, [column.identityY, column.noticeY, column.actionY]) {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), anchor: .topLeading, proposal: part)
        }
    }

    private func column(_ subviews: Subviews, width: CGFloat) -> AuthLayout.Column {
        guard subviews.count == 3 else { return .init(identityY: 0, noticeY: 0, actionY: 0, height: viewport) }
        let part = ProposedViewSize(width: min(width, AuthLayout.actionWidth), height: nil)
        let heights = subviews.map { $0.sizeThatFits(part).height }
        return AuthLayout.column(viewport: viewport, identity: heights[0], notice: heights[1], action: heights[2])
    }
}

/// The open inner display's two pages, placed by `AuthLayout.spread`. Its
/// subviews are the identity, the notice (an empty view when there is none)
/// and the action.
private struct AuthSpread: Layout {
    /// The visible height the pages fill when they fit.
    var viewport: CGFloat
    var left: ClosedRange<CGFloat>
    var right: ClosedRange<CGFloat>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: spread(subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let spread = spread(subviews)
        let line = bounds.minY + spread.lineY
        let identity = subviews[0].dimensions(in: leftPart)[.authActionLine]
        let action = subviews[2].dimensions(in: rightPart)[.authActionLine]
        subviews[0].place(at: CGPoint(x: bounds.minX + left.lowerBound, y: line - identity),
                          anchor: .topLeading, proposal: leftPart)
        subviews[1].place(at: CGPoint(x: bounds.minX + right.lowerBound, y: bounds.minY + spread.noticeY),
                          anchor: .topLeading, proposal: rightPart)
        subviews[2].place(at: CGPoint(x: bounds.minX + right.lowerBound, y: line - action),
                          anchor: .topLeading, proposal: rightPart)
    }

    private var leftPart: ProposedViewSize {
        ProposedViewSize(width: left.upperBound - left.lowerBound, height: nil)
    }

    private var rightPart: ProposedViewSize {
        ProposedViewSize(width: min(right.upperBound - right.lowerBound, AuthLayout.actionWidth), height: nil)
    }

    private func spread(_ subviews: Subviews) -> AuthLayout.Spread {
        guard subviews.count == 3 else { return .init(lineY: 0, noticeY: 0, height: viewport) }
        let identity = subviews[0].dimensions(in: leftPart)
        let action = subviews[2].dimensions(in: rightPart)
        return AuthLayout.spread(
            viewport: viewport,
            identity: .init(above: identity[.authActionLine], below: identity.height - identity[.authActionLine]),
            action: .init(above: action[.authActionLine], below: action.height - action[.authActionLine]),
            notice: subviews[1].sizeThatFits(rightPart).height)
    }
}

/// Where the sign-in page puts its parts. One column on a compact width, with
/// the button pinned where every page's capsule sits. On iPhone Duo's open
/// inner display, the name on the page before the hinge and the button on the
/// page after it, level with the name, so nothing is centred across the crease.
///
/// A failure's sentence appears directly above the button in both poses, so
/// it is read before the control that acts on it. Where there is room it
/// moves nothing; where there is not (large text), the page scrolls instead
/// of drawing one part over another or off the display.
struct AuthPage<Identity: View, Notice: View, Action: View>: View {
    @ViewBuilder var identity: () -> Identity
    @ViewBuilder var notice: () -> Notice
    @ViewBuilder var action: () -> Action

    @Environment(\.paneGeometry) private var pane

    var body: some View {
        if let pane, pane.pose == .landscape, let right = pane.rightPage {
            GeometryReader { proxy in
                ScrollView {
                    AuthSpread(viewport: proxy.size.height, left: pane.leftPage, right: right) {
                        identity()
                            .accessibilitySortPriority(3)
                        noticeBlock
                        action()
                            .accessibilityElement(children: .contain)
                            .accessibilitySortPriority(1)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            let inset = pane?.leftPage.lowerBound ?? PaneGeometry.foldedInset
            GeometryReader { proxy in
                ScrollView {
                    AuthColumn(viewport: max(0, proxy.size.height - PaneGeometry.capsuleBottomInset)) {
                        identity()
                            .accessibilitySortPriority(3)
                        noticeBlock
                        action()
                            .accessibilityElement(children: .contain)
                            .accessibilitySortPriority(1)
                    }
                    .padding(.horizontal, inset)
                    .padding(.bottom, PaneGeometry.capsuleBottomInset)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    /// Always one view, empty when nothing failed, and read where it is seen:
    /// after the name and before the button it sits above.
    private var noticeBlock: some View {
        VStack(alignment: .leading, spacing: 0) { notice() }
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(2)
    }
}

/// The app's mark, its name and what it is, set the way Today sets a reading:
/// one large rounded figure, then a sentence whose first clause carries it.
private struct AuthIdentity: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    private static let markSize: CGFloat = 48

    private var nameRole: Theme.TypeRole { .heroFigure(size: AuthLayout.nameSize) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mark
            Text("Coach")
                .typeRole(nameRole)
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .alignmentGuide(.authActionLine) { dimensions in
                    dimensions[.firstTextBaseline]
                        - nameRole.scaledSize(dynamicTypeSize) * AuthLayout.nameCapHeight / 2
                }
                .padding(.leading, -AuthLayout.nameSize * AuthLayout.nameSideBearing)
                .padding(.top, 12)
            // "Coach" is the page's heading by itself; the two sentences
            // under it are one element, read without a comma between them.
            VStack(alignment: .leading, spacing: 0) {
                Text(AuthLayout.promise)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                Text(AuthLayout.tagline)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            .typeRole(.heroCaption)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HeroCaptionView.spoken([AuthLayout.promise, AuthLayout.tagline]))
            .accessibilityAddTraits(.isStaticText)
        }
        .frame(maxWidth: AuthLayout.actionWidth, alignment: .leading)
    }

    /// The app icon itself, in its own colors in both appearances: the tile
    /// the person just tapped. On a dark page a hairline gives the dark tile
    /// its edge.
    private var mark: some View {
        let tile = RoundedRectangle(cornerRadius: Self.markSize * 0.225, style: .continuous)
        return Image(decorative: "Mark")
            .resizable()
            .frame(width: Self.markSize, height: Self.markSize)
            .clipShape(tile)
            .overlay {
                if colorScheme == .dark {
                    tile.strokeBorder(Theme.Palette.ink3, lineWidth: 0.5)
                }
            }
    }
}

/// After a failure that spared Apple's token, the same button sends it
/// again: one control, and no second trip through Apple's sheet. Apple's
/// button cannot be given another action, so a clear layer over it takes the
/// tap, and assistive technologies get one button with the same name.
private struct PendingSignIn: ViewModifier {
    let retry: (() -> Void)?

    func body(content: Content) -> some View {
        if let retry {
            content
                .accessibilityRepresentation {
                    Button("Sign in with Apple", action: retry)
                        .accessibilityIdentifier("sign-in-retry")
                }
                .overlay {
                    Color.clear
                        .contentShape(Capsule())
                        .onTapGesture(perform: retry)
                        .accessibilityHidden(true)
                }
        } else {
            content
        }
    }
}

/// What went wrong and what to do, set as every failure in the app is
/// (`LoadFailureView`): a semibold sentence, then a quiet one. The button
/// under it is the one way to act on it.
private struct AuthFailureNote: View {
    let failure: AuthFailure

    var body: some View {
        HeroCaptionView(lead: failure.lead, quiet: failure.advice)
            .accessibilityIdentifier("sign-in-error")
    }
}

/// "Signing you in…" under the button while the session is being made.
private struct AuthProgressNote: View {
    let isVisible: Bool

    var body: some View {
        // Its line is reserved by the caller; the spinner exists only while it
        // shows, so nothing animates on an idle page.
        if isVisible {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Signing you in…")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Signing you in")
        }
    }
}

#Preview {
    AuthView(onSignedIn: {})
}
