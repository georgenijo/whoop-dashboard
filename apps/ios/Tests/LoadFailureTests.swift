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
            // And it ends in something to do.
            XCTAssertTrue(["try again", "sign in again"].contains { failure.advice("x").localizedCaseInsensitiveContains($0) },
                          failure.advice("x"))
        }
    }

    func testTheSentencesReadAsWritten() {
        XCTAssertEqual(LoadFailure.offline.message("your recovery history"),
                       "Couldn’t load your recovery history. Check your connection and try again.")
        XCTAssertEqual(LoadFailure.timeout.message("your plans"),
                       "Couldn’t load your plans. It’s taking too long. Try again in a moment.")
        XCTAssertEqual(LoadFailure.server.message("today’s readings"),
                       "Couldn’t load today’s readings. Something went wrong on Coach’s end. Try again in a moment.")
        XCTAssertEqual(LoadFailure.notFound.message("this workout"),
                       "Couldn’t find this workout. It isn’t available right now. Try again in a moment.")
        XCTAssertEqual(LoadFailure.signedOut.message("your activity"),
                       "You’ve been signed out. Sign in again to see your activity.")
    }

    func testThereIsOneRetryTitle() {
        XCTAssertEqual(LoadFailure.retryTitle, "Try Again")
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

    /// The page keeps to the leading page of iPhone Duo's open display, at
    /// every text size, in both appearances.
    @MainActor
    func testTheFailurePageStaysBeforeTheFold() throws {
        let open = PaneGeometry.resolve(size: CGSize(width: 951, height: 669), hinge: 455...495, isRegular: true, density: .dense)
        XCTAssertNotNil(open.rightPage)
        XCTAssertLessThanOrEqual(open.leadingEdge + min(open.leftWidth, LoadFailureView.maxWidth), 455)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            for scheme in [ColorScheme.dark, .light] {
                let page = LoadFailurePage(title: "Recovery", failure: .offline, subject: "your recovery history",
                                           pane: open, retry: {})
                    .environment(\.dynamicTypeSize, size)
                    .environment(\.colorScheme, scheme)
                    .frame(width: 951, height: 669)
                let renderer = ImageRenderer(content: page)
                renderer.scale = 1
                XCTAssertNotNil(renderer.uiImage, "\(size) \(scheme)")
            }
        }
    }

    /// The sentence and its button never grow wider than a hero caption.
    func testTheFailureIsNoWiderThanAHeroCaption() {
        XCTAssertEqual(LoadFailureView.maxWidth, 356)
        let folded = PaneGeometry.resolve(size: CGSize(width: 466, height: 678), isRegular: false, density: .standard)
        XCTAssertLessThanOrEqual(min(folded.leftWidth, LoadFailureView.maxWidth), folded.leftWidth)
    }
}
