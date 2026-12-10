import SwiftUI
import XCTest
@testable import Coach

/// A failed load says what is missing and what to do, the same way everywhere.
final class LoadFailureTests: XCTestCase {
    // MARK: Errors map to a reason once

    func testATransportErrorIsOfflineOrATimeout() {
        XCTAssertEqual(LoadFailure(APIError.network(URLError(.notConnectedToInternet))), .offline)
        XCTAssertEqual(LoadFailure(APIError.network(URLError(.cannotConnectToHost))), .offline)
        XCTAssertEqual(LoadFailure(APIError.network(URLError(.networkConnectionLost))), .offline)
        XCTAssertEqual(LoadFailure(APIError.network(URLError(.timedOut))), .timeout)
        // A URLSession error that was never wrapped reads the same.
        XCTAssertEqual(LoadFailure(URLError(.timedOut)), .timeout)
        XCTAssertEqual(LoadFailure(URLError(.dataNotAllowed)), .offline)
    }

    func testAStatusMapsToWhatThePersonCanDo() {
        XCTAssertEqual(LoadFailure(APIError.serverError(404)), .notFound)
        XCTAssertEqual(LoadFailure(APIError.serverError(410)), .notFound)
        XCTAssertEqual(LoadFailure(APIError.serverError(408)), .timeout)
        XCTAssertEqual(LoadFailure(APIError.serverError(504)), .timeout)
        for status in [400, 403, 429, 500, 502, 503] {
            XCTAssertEqual(LoadFailure(APIError.serverError(status)), .server, "\(status)")
        }
        XCTAssertEqual(LoadFailure(APIError.unauthorized), .signedOut)
    }

    /// Today, Plans and Activity exist for every account, so a "not found"
    /// there is Coach's fault and can be tried again.
    func testAPageEveryAccountHasIsNeverMissing() {
        XCTAssertEqual(LoadFailure(APIError.serverError(404), canBeMissing: false), .server)
        XCTAssertEqual(LoadFailure(APIError.serverError(410), canBeMissing: false), .server)
        XCTAssertEqual(LoadFailure(APIError.network(URLError(.timedOut)), canBeMissing: false), .timeout)
        XCTAssertTrue(LoadFailure.server.offersRetry)
    }

    /// Asking again for something that is not there cannot help, so there is
    /// no button, and the sentence does not promise one.
    func testNotFoundOffersNoRetryAndDoesNotPromiseOne() {
        for failure in LoadFailure.allCases {
            XCTAssertEqual(failure.offersRetry, failure != .notFound, "\(failure)")
        }
        XCTAssertFalse(LoadFailure.notFound.message("this workout").localizedCaseInsensitiveContains("try again"))
        XCTAssertEqual(LoadFailure.notFound.message("this workout", missing: "It may have been deleted."),
                       "Couldn’t load this workout. It may have been deleted.")
        // A page's own sentence is only for the missing case.
        XCTAssertEqual(LoadFailure.offline.message("this workout", missing: "It may have been deleted."),
                       "Couldn’t load this workout. Check your connection and try again.")
    }

    func testAnythingUnreadableIsCoachsProblem() {
        XCTAssertEqual(LoadFailure(APIError.badResponse), .server)
        XCTAssertEqual(LoadFailure(APIError.decode(URLError(.cannotParseResponse))), .server)
        XCTAssertEqual(LoadFailure(APIError.conflict(code: "model_changed")), .server)
        XCTAssertEqual(LoadFailure(NSError(domain: "anything", code: 7)), .server)
    }

    // MARK: Sentences

    private let subjects = ["your recovery history", "today’s readings", "your plans", "your activity", "this workout"]

    func testEverySentenceIsPlainWordsWithNoStatusCode() {
        for failure in LoadFailure.allCases {
            for subject in subjects {
                let message = failure.message(subject)
                XCTAssertNil(message.rangeOfCharacter(from: .decimalDigits), message)
                for word in ["(", ")", "error", "server", "request", "response", "HTTP", "nil", "null", "token"] {
                    XCTAssertFalse(message.localizedCaseInsensitiveContains(word), "\(message) says \(word)")
                }
                XCTAssertTrue(failure.lead(subject).hasSuffix("."), message)
                XCTAssertTrue(failure.advice(subject).hasSuffix("."), message)
                XCTAssertFalse(message.contains(".."), message)
            }
        }
    }

    func testEverySentenceSaysWhatIsMissingAndWhatToDo() {
        for failure in LoadFailure.allCases {
            let message = failure.message("your recovery history")
            // What is missing is named somewhere in the two sentences.
            XCTAssertTrue(message.contains("your recovery history"), message)
            // And, when there is something to do, it ends in it.
            guard failure.offersRetry else { continue }
            XCTAssertTrue(["try again", "sign in again"].contains { failure.advice("x").localizedCaseInsensitiveContains($0) },
                          failure.advice("x"))
        }
    }

    func testTheSentencesReadAsWritten() {
        XCTAssertEqual(LoadFailure.offline.message("your recovery history"),
                       "Couldn’t load your recovery history. Check your connection and try again.")
        XCTAssertEqual(LoadFailure.timeout.message("your plans"),
                       "Couldn’t load your plans. It’s taking too long. Try again in\u{00A0}a\u{00A0}moment.")
        XCTAssertEqual(LoadFailure.server.message("today’s readings"),
                       "Couldn’t load today’s readings. Coach isn’t answering. Try again in\u{00A0}a\u{00A0}moment.")
        XCTAssertEqual(LoadFailure.notFound.message("this workout"),
                       "Couldn’t load this workout. It isn’t available on Coach yet.")
        XCTAssertEqual(LoadFailure.signedOut.message("your activity"),
                       "You’ve been signed out. Sign in again to see your activity.")
    }

    func testThereIsOneRetryTitle() {
        XCTAssertEqual(LoadFailure.retryTitle, "Try Again")
        XCTAssertEqual(LoadFailure.retryingTitle, "Trying Again…")
    }

    /// Sign-in and a failed load say the same thing for the same reason.
    func testSignInUsesTheSameAdvice() {
        XCTAssertEqual(AuthFailure.server.advice, LoadFailure.server.advice("x"))
        XCTAssertEqual(AuthFailure.connection.advice, LoadFailure.offline.advice("x"))
        for failure in [AuthFailure.apple, .connection, .server, .rejected, .storage] {
            XCTAssertEqual(failure.message, "\(failure.lead) \(failure.advice)")
        }
        XCTAssertEqual(AuthFailure.storage.lead, "Couldn’t save your sign-in on this iPhone.")
        XCTAssertEqual(AuthFailure.storage.advice, "Sign in again.")
    }

    /// The quiet line on a page that kept its data is a sentence, in
    /// sentence case, and says why when the reason is the connection.
    func testARefreshLineSaysWhyInSentenceCase() {
        XCTAssertEqual(LoadFailure.offline.refreshLine, "You’re offline. Try again.")
        XCTAssertEqual(LoadFailure.server.refreshLine, "Couldn’t refresh. Try again.")
        XCTAssertEqual(LoadFailure.timeout.refreshLine, "Couldn’t refresh. Try again.")
        for failure in LoadFailure.allCases {
            XCTAssertFalse(failure.refreshLine.contains("Try Again"), failure.refreshLine)
            XCTAssertNil(failure.refreshLine.rangeOfCharacter(from: .decimalDigits))
        }
    }

    // MARK: Retrying

    /// A second tap while a retry runs starts nothing.
    @MainActor
    func testASecondTapDuringARetryDoesNotLoadAgain() async {
        let retry = LoadRetry()
        var loads = 0
        var release: CheckedContinuation<Void, Never>?
        let first = Task { @MainActor in
            await retry.run(minimum: .zero) {
                loads += 1
                await withCheckedContinuation { release = $0 }
            }
        }
        while release == nil { await Task.yield() }
        XCTAssertTrue(retry.isRunning)
        let ranAgain = await retry.run(minimum: .zero) { loads += 1 }
        XCTAssertFalse(ranAgain)
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(retry.finished, 0)
        release?.resume()
        let ran = await first.value
        XCTAssertTrue(ran)
        XCTAssertFalse(retry.isRunning)
        XCTAssertEqual(retry.finished, 1)
        // And once it has ended, the next tap loads again.
        await retry.run(minimum: .zero) { loads += 1 }
        XCTAssertEqual(loads, 2)
        XCTAssertEqual(retry.finished, 2)
    }

    /// A retry that fails at once still shows as running long enough to see.
    @MainActor
    func testAnInstantFailureStillShowsAsTrying() async {
        XCTAssertGreaterThanOrEqual(LoadRetry.minimumAttempt, .milliseconds(500))
        XCTAssertEqual(AuthLayout.minimumAttempt, LoadRetry.minimumAttempt)
        let retry = LoadRetry()
        let started = ContinuousClock.now
        await retry.run(minimum: .milliseconds(150)) {}
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - started, .milliseconds(150))
        XCTAssertEqual(retry.finished, 1)
    }

    /// Activity's store answers one reload at a time.
    @MainActor
    func testActivityReloadsOneAtATime() async {
        ReloadCounter.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReloadCounter.self]
        let api = APIClient(baseURL: URL(string: "https://coach.invalid")!, session: URLSession(configuration: configuration))
        let store = ActivityStore()
        async let first: Void = store.reload(api: api)
        async let second: Void = store.reload(api: api)
        _ = await (first, second)
        XCTAssertEqual(ReloadCounter.activityRequests, 1)
        XCTAssertEqual(store.phase, .failed(.server))
    }

    func testEveryMetricHistoryNamesItself() {
        XCTAssertEqual(MetricKind.recovery.historySubject, "your recovery history")
        XCTAssertEqual(MetricKind.hrv.historySubject, "your heart rate variability history")
        for kind in MetricKind.allCases {
            XCTAssertTrue(kind.historySubject.hasPrefix("your "), kind.historySubject)
            XCTAssertEqual(kind.historySubject, kind.historySubject.lowercased())
        }
    }

    // MARK: Layout

    private static let open = PaneGeometry.resolve(size: CGSize(width: 951, height: 669), hinge: 455...495,
                                                   isRegular: true, density: .dense)
    private static let folded = PaneGeometry.resolve(size: CGSize(width: 466, height: 678), isRegular: false,
                                                     density: .standard)

    /// What a laid-out page draws: the box around its ink, and the rows of
    /// ink from the top (a line of text or the button), in points.
    private struct Ink {
        var box: CGRect
        var rows: [ClosedRange<Int>]
    }

    @MainActor
    private func ink<Accessory: View>(_ page: LoadFailurePage<Accessory>, size: CGSize,
                                      type: DynamicTypeSize = .large) throws -> Ink {
        let renderer = ImageRenderer(content: page.column
            .environment(\.dynamicTypeSize, type)
            .environment(\.colorScheme, .dark)
            .frame(width: size.width, alignment: .topLeading))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage?.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, maxX = -1
        var inked: [Int] = []
        for y in 0..<height {
            var any = false
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 24 {
                any = true
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
            if any { inked.append(y) }
        }
        let first = try XCTUnwrap(inked.first), last = try XCTUnwrap(inked.last)
        var rows: [ClosedRange<Int>] = []
        for y in inked {
            if let previous = rows.last, y - previous.upperBound <= 2 {
                rows[rows.count - 1] = previous.lowerBound...y
            } else {
                rows.append(y...y)
            }
        }
        return Ink(box: CGRect(x: minX, y: first, width: maxX - minX + 1, height: last - first + 1), rows: rows)
    }

    /// Everything the page draws keeps to the leading page of iPhone Duo's
    /// open display, at every text size.
    @MainActor
    func testTheFailureStaysBeforeTheFold() throws {
        XCTAssertNotNil(Self.open.rightPage)
        for type in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            for failure in [LoadFailure.offline, .server] {
                let page = LoadFailurePage(title: "Heart rate variability", failure: failure,
                                           subject: "your heart rate variability history", pane: Self.open, retry: {})
                let drawn = try ink(page, size: Self.open.size, type: type).box
                XCTAssertGreaterThanOrEqual(drawn.minX, Self.open.leadingEdge - 4, "\(type) \(failure)")
                XCTAssertLessThanOrEqual(drawn.maxX, 455, "\(type) \(failure)")
            }
        }
    }

    /// The failure starts the same distance under the title block whether
    /// that block ends in a bare title or in a date: no empty row is held
    /// under a bare title.
    @MainActor
    func testTheFailureSitsTheSameDistanceUnderEveryTitle() throws {
        let bare = try ink(LoadFailurePage(title: "Plans", failure: .offline, subject: "your plans",
                                           pane: Self.folded, retry: {}), size: Self.folded.size).rows
        let dated = try ink(LoadFailurePage(title: "Today", subtitle: "Thursday, December 10", failure: .offline,
                                            subject: "today’s readings", pane: Self.folded, retry: {}),
                            size: Self.folded.size).rows
        // Rows: the title, (the date,) the two sentences, the button.
        XCTAssertEqual(bare.count, 4)
        XCTAssertEqual(dated.count, 5)
        let bareGap = bare[1].lowerBound - bare[0].upperBound
        let datedGap = dated[2].lowerBound - dated[1].upperBound
        XCTAssertLessThanOrEqual(abs(bareGap - datedGap), 8, "\(bareGap) against \(datedGap)")
        // The titles start at the same height.
        XCTAssertEqual(bare[0].lowerBound, dated[0].lowerBound, accuracy: 2)
    }

    /// A pushed page whose own title comes with its data still starts with a
    /// title, on the line every other page's title sits on: no empty band.
    @MainActor
    func testAFailedWorkoutStartsWithATitleWhereEveryTitleSits() throws {
        let workout = try ink(LoadFailurePage(title: "Workout", failure: .notFound, subject: "this workout",
                                              missing: "It may have been deleted.", pane: Self.folded, retry: {}),
                              size: Self.folded.size).rows
        let plans = try ink(LoadFailurePage(title: "Plans", failure: .offline, subject: "your plans",
                                            pane: Self.folded, retry: {}), size: Self.folded.size).rows
        XCTAssertEqual(workout[0].lowerBound, plans[0].lowerBound, accuracy: 3)
        XCTAssertEqual(workout[1].lowerBound, plans[1].lowerBound, accuracy: 3)
    }

    /// "in a moment." cannot be split, so a narrow column never ends on
    /// "a moment." alone. Sign-in shows the same words.
    func testInAMomentStaysTogether() {
        for advice in [LoadFailure.server.advice("x"), LoadFailure.timeout.advice("x"), AuthFailure.server.advice] {
            XCTAssertTrue(advice.hasSuffix("Try again in\u{00A0}a\u{00A0}moment."), advice)
        }
    }

    /// VoiceOver reads a caption's lines as sentences: a space after a full
    /// stop, a comma only after a line that does not end one.
    func testACaptionIsSpokenWithoutACommaAfterAFullStop() {
        XCTAssertEqual(HeroCaptionView.spoken(["Couldn’t load your plans.", nil, "Check your connection and try again."]),
                       "Couldn’t load your plans. Check your connection and try again.")
        XCTAssertEqual(HeroCaptionView.spoken(["Longest run", "PB", "8.4 mi on Sunday."]),
                       "Longest run, PB, 8.4 mi on Sunday.")
        XCTAssertEqual(HeroCaptionView.spoken([AuthLayout.promise, AuthLayout.tagline]),
                       "Your recovery, sleep and training. Explained every morning by your AI coach.")
    }

    /// Something that is not there shows its sentence and no button.
    @MainActor
    func testAMissingPageShowsNoButton() throws {
        func rows(_ failure: LoadFailure) throws -> Int {
            try ink(LoadFailurePage(title: "Recovery", failure: failure, subject: "this workout",
                                    missing: "It may have been deleted.", pane: Self.folded, retry: {}),
                    size: Self.folded.size).rows.count
        }
        XCTAssertEqual(try rows(.offline), 4)
        XCTAssertEqual(try rows(.notFound), 3)
    }
}

/// Counts the Activity page's requests and answers each with a 500.
private final class ReloadCounter: URLProtocol {
    private static let lock = NSLock()
    private static var count = 0

    static var activityRequests: Int { lock.withLock { count } }
    static func reset() { lock.withLock { count = 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if request.url?.path == "/api/ios/activity" { Self.lock.withLock { Self.count += 1 } }
        let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
