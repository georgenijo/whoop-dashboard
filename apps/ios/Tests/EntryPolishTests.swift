import SwiftUI
import XCTest
@testable import Coach

/// The first screens a person meets: sign-in, device setup, and the sheets.
final class EntryPolishTests: XCTestCase {
    // MARK: Sign in with Apple

    func testTheAppleButtonIsWhiteOnADarkPageAndBlackOnALightOne() {
        XCTAssertEqual(AppleButtonTone.resolve(.dark), .white)
        XCTAssertEqual(AppleButtonTone.resolve(.light), .black)
    }

    func testEverySignInFailureIsPlainWords() {
        let all: [AuthFailure] = [.apple, .connection, .server, .rejected, .storage]
        for failure in all {
            let message = failure.message
            XCTAssertTrue(message.hasSuffix("."), message)
            // Nothing a developer would say.
            for word in ["server", "token", "error", "(", "response", "nil"] {
                XCTAssertFalse(message.localizedCaseInsensitiveContains(word), "\(message) says \(word)")
            }
            // The button is the only control, so the sentence itself says what to do.
            XCTAssertTrue(["try again", "sign in"].contains { message.localizedCaseInsensitiveContains($0) }, message)
            // No status code or number of any kind.
            XCTAssertNil(message.rangeOfCharacter(from: .decimalDigits), message)
        }
        XCTAssertEqual(AuthFailure.connection.message, "Couldn’t sign you in. Check your connection and try again.")
        XCTAssertEqual(AuthFailure.storage.message, "Couldn’t save your sign-in on this iPhone. Sign in again.")
    }

    func testSideBySideSheetPagesStartTheirCapitalsLevel() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3] {
            for trailing in [Theme.TypeRole.sectionLabel, .heroCaption] {
                let drop = SheetFold.capDrop(leading: .pageTitle, trailing: trailing, size)
                // A small first line sits lower, by a few points, never a line.
                XCTAssertGreaterThan(drop, 0)
                XCTAssertLessThan(drop, Theme.TypeRole.pageTitle.scaledSize(size) / 2)
                XCTAssertEqual(SheetFold.capTop(trailing, size) + drop, SheetFold.capTop(.pageTitle, size), accuracy: 0.001)
            }
        }
        XCTAssertEqual(SheetFold.capDrop(leading: .pageTitle, trailing: .pageTitle, .large), 0)
    }

    func testAnExchangeErrorMapsToWhatThePersonCanDo() {
        XCTAssertEqual(AuthFailure.exchange(APIError.network(URLError(.notConnectedToInternet))), .connection)
        XCTAssertEqual(AuthFailure.exchange(APIError.unauthorized), .rejected)
        XCTAssertEqual(AuthFailure.exchange(APIError.serverError(500)), .server)
        XCTAssertEqual(AuthFailure.exchange(APIError.badResponse), .server)
        XCTAssertEqual(AuthFailure.exchange(APIError.decode(URLError(.cannotParseResponse))), .server)
        XCTAssertEqual(AuthFailure.exchange(URLError(.timedOut)), .server)
    }

    func testOnlyAFailureThatSparedApplesTokenOffersTryAgain() {
        XCTAssertTrue(AuthFailure.connection.canRetry)
        XCTAssertTrue(AuthFailure.server.canRetry)
        XCTAssertTrue(AuthFailure.storage.canRetry)
        // Apple's sheet failed, or Coach refused the token: sign in again.
        XCTAssertFalse(AuthFailure.apple.canRetry)
        XCTAssertFalse(AuthFailure.rejected.canRetry)
    }

    func testTheTaglineSaysCoachIsSoftware() {
        XCTAssertTrue(AuthLayout.tagline.contains("AI"))
        XCTAssertFalse(AuthLayout.tagline.localizedCaseInsensitiveContains("by a coach"))
    }

    func testAFixtureNamesEverySignInFailure() {
        for failure in [AuthFailure.apple, .connection, .server, .rejected, .storage] {
            XCTAssertEqual(AuthFailure(rawValue: failure.rawValue), failure)
        }
        XCTAssertNil(AuthFailure(rawValue: "nonsense"))
    }

    // MARK: Sign-in page layout

    /// Duo folded at the default text size: 630 pt of page, a 190 pt name
    /// block and the 84 pt button block.
    func testAFailureMovesNothingWhereThereIsRoom() {
        let quiet = AuthLayout.column(viewport: 630, identity: 190, notice: 0, action: 84)
        let failed = AuthLayout.column(viewport: 630, identity: 190, notice: 64, action: 84)
        XCTAssertEqual(quiet.height, 630)
        XCTAssertEqual(failed.height, 630)
        XCTAssertEqual(quiet.actionY, 546)
        XCTAssertEqual(failed.actionY, quiet.actionY)
        XCTAssertEqual(failed.identityY, quiet.identityY)
        // A third of the way down the room above the button.
        XCTAssertEqual(quiet.identityY, (630 - 84 - 190) / 3, accuracy: 0.001)
        // The sentence sits directly above the button.
        XCTAssertEqual(failed.noticeY + 64 + AuthLayout.noticeGap, failed.actionY)
    }

    func testTheNameGivesWayBeforeAFailureTouchesIt() {
        // A taller name block (larger text): at rest it would end 6 pt above
        // the sentence, so it moves up to keep the minimum gap.
        let column = AuthLayout.column(viewport: 630, identity: 330, notice: 110, action: 84)
        XCTAssertEqual(column.height, 630)
        XCTAssertGreaterThanOrEqual(column.identityY, AuthLayout.minimumGap)
        XCTAssertEqual(column.identityY + 330 + AuthLayout.minimumGap, column.noticeY, accuracy: 0.001)
    }

    /// The largest accessibility sizes on Duo folded: nothing fits, so the
    /// page grows and scrolls. No part may ever overlap another.
    func testAtTheLargestTextThePageScrollsInsteadOfOverlapping() {
        for (identity, notice) in [(CGFloat(420), CGFloat(0)), (420, 150), (520, 260), (700, 400)] {
            let column = AuthLayout.column(viewport: 630, identity: identity, notice: notice, action: 120)
            XCTAssertGreaterThanOrEqual(column.identityY, AuthLayout.minimumGap)
            XCTAssertLessThanOrEqual(column.identityY + identity + AuthLayout.minimumGap, column.noticeY + 0.001)
            XCTAssertLessThanOrEqual(column.noticeY + notice, column.actionY)
            XCTAssertEqual(column.actionY + 120, column.height, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(column.height, 630)
        }
        XCTAssertGreaterThan(AuthLayout.column(viewport: 630, identity: 520, notice: 260, action: 120).height, 630)
    }

    // MARK: Sign-in on the open inner display

    /// Duo open at the default text size: 669 pt of page; the name's line is
    /// 130 pt under its block's top and 110 pt above its end; the button's
    /// middle is 25 pt under its top, and its reserved line ends 59 pt below.
    private let openName = AuthLayout.Extent(above: 130, below: 110)
    private let openAction = AuthLayout.Extent(above: 25, below: 59)

    func testUnfoldedAFailureGoesAboveTheButtonAndMovesNothing() {
        let quiet = AuthLayout.spread(viewport: 669, identity: openName, action: openAction, notice: 0)
        let failed = AuthLayout.spread(viewport: 669, identity: openName, action: openAction, notice: 64)
        XCTAssertEqual(quiet.height, 669)
        XCTAssertEqual(failed.height, 669)
        // The name is centred on its page, and the button is level with it.
        XCTAssertEqual(quiet.lineY, (669 - 240) / 2 + 130, accuracy: 0.001)
        XCTAssertEqual(failed.lineY, quiet.lineY)
        // The sentence ends one gap above the button's top edge.
        XCTAssertEqual(failed.noticeY + 64 + AuthLayout.noticeGap, failed.lineY - 25, accuracy: 0.001)
    }

    /// One position in both poses: the sentence sits the same distance above
    /// the button folded and unfolded.
    func testTheFailureSitsAboveTheButtonInBothPoses() {
        let column = AuthLayout.column(viewport: 630, identity: 190, notice: 64, action: 84)
        let spread = AuthLayout.spread(viewport: 669, identity: openName, action: openAction, notice: 64)
        let buttonTop = spread.lineY - openAction.above
        XCTAssertEqual(column.actionY - (column.noticeY + 64), AuthLayout.noticeGap)
        XCTAssertEqual(buttonTop - (spread.noticeY + 64), AuthLayout.noticeGap, accuracy: 0.001)
    }

    /// The largest accessibility sizes: the sentence wraps to many lines. It
    /// pushes the button down, never itself off the top.
    func testUnfoldedAtTheLargestTextNothingLeavesThePage() {
        let names = [openName, .init(above: 200, below: 260), .init(above: 260, below: 520)]
        for name in names {
            for notice in [CGFloat(0), 120, 260, 420, 700] {
                let action = AuthLayout.Extent(above: 25, below: 90)
                let spread = AuthLayout.spread(viewport: 669, identity: name, action: action, notice: notice)
                // Both pages, and the sentence, start at or below the page inset.
                XCTAssertGreaterThanOrEqual(spread.lineY - name.above, AuthLayout.minimumGap - 0.001)
                XCTAssertGreaterThanOrEqual(spread.noticeY, AuthLayout.minimumGap - 0.001)
                // The sentence ends above the button, and everything ends on the page.
                if notice > 0 {
                    XCTAssertEqual(spread.noticeY + notice + AuthLayout.noticeGap, spread.lineY - action.above, accuracy: 0.001)
                }
                XCTAssertLessThanOrEqual(spread.lineY + action.below, spread.height - AuthLayout.minimumGap + 0.001)
                XCTAssertLessThanOrEqual(spread.lineY + name.below, spread.height - AuthLayout.minimumGap + 0.001)
                XCTAssertGreaterThanOrEqual(spread.height, 669)
            }
        }
        // What cannot fit makes the page taller, and it scrolls.
        let tall = AuthLayout.spread(viewport: 669, identity: openName,
                                     action: .init(above: 25, below: 90), notice: 700)
        XCTAssertGreaterThan(tall.height, 669)
    }

    func testAQuickFailureStillShowsThatSignInWasTried() {
        XCTAssertGreaterThanOrEqual(AuthLayout.minimumAttempt, .milliseconds(500))
        // The sentence does not ask for a wait the button ignores.
        XCTAssertFalse(AuthFailure.server.message.contains("minute"))
    }

    func testTheNameIsNoLargerUnfoldedThanFolded() {
        XCTAssertEqual(AuthLayout.nameSize, 96)
    }

    // MARK: Sheet surface

    func testASheetsTwoPagesStartOnTheSheetMargin() throws {
        XCTAssertEqual(SheetFold.pageMargin, SheetSurface.margin)
        let columns = try XCTUnwrap(SheetFold.columns(.init(width: 704, hinge: 332...372)))
        XCTAssertEqual(columns.leading.lowerBound, SheetSurface.margin)
        XCTAssertEqual(columns.trailing.upperBound, 704 - SheetSurface.margin)
    }

    func testASheetsLeadingPageStaysPutOnlyWhenAllOfItFits() {
        XCTAssertTrue(SheetFold.pinsLeading(height: 120, viewport: 560))
        // Large text at half height: a page taller than the sheet scrolls.
        XCTAssertFalse(SheetFold.pinsLeading(height: 420, viewport: 330))
        XCTAssertFalse(SheetFold.pinsLeading(height: 330, viewport: 330))
    }

    func testADarkSheetSitsOneStepForwardOfItsCanvas() {
        // On pure black a single step is invisible, so the sheet starts at the floor.
        XCTAssertEqual(SheetSurface.lift(.init(red: 0, green: 0, blue: 0)), SheetSurface.floor)
        // On a dark-gray canvas it is exactly one step lighter.
        let gray = SheetSurface.RGB(red: 26 / 255, green: 25 / 255, blue: 24 / 255)
        let lifted = SheetSurface.lift(gray)
        XCTAssertEqual(lifted.red, 36 / 255, accuracy: 0.0001)
        XCTAssertEqual(lifted.green, 35 / 255, accuracy: 0.0001)
        XCTAssertEqual(lifted.blue, 34 / 255, accuracy: 0.0001)
        // Never past white.
        XCTAssertEqual(SheetSurface.lift(.init(red: 1, green: 1, blue: 1)), .init(red: 1, green: 1, blue: 1))
    }

    func testTheSheetSurfaceIsTheCanvasInLightAndLighterThanItInDark() {
        func components(_ color: Color, _ style: UIUserInterfaceStyle) -> (CGFloat, CGFloat, CGFloat) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return (red, green, blue)
        }
        let lightSheet = components(SheetSurface.color, .light)
        let lightCanvas = components(Theme.Palette.canvas, .light)
        XCTAssertEqual(lightSheet.0, lightCanvas.0, accuracy: 0.001)
        XCTAssertEqual(lightSheet.1, lightCanvas.1, accuracy: 0.001)
        XCTAssertEqual(lightSheet.2, lightCanvas.2, accuracy: 0.001)

        let darkSheet = components(SheetSurface.color, .dark)
        let darkCanvas = components(Theme.Palette.canvas, .dark)
        XCTAssertGreaterThanOrEqual(darkSheet.0 - darkCanvas.0, SheetSurface.step - 0.001)
        XCTAssertGreaterThanOrEqual(darkSheet.1 - darkCanvas.1, SheetSurface.step - 0.001)
        XCTAssertGreaterThanOrEqual(darkSheet.2 - darkCanvas.2, SheetSurface.step - 0.001)
    }

    // MARK: Device setup around the hinge

    func testASetupStepTakesAPageEachSideOfTheHinge() throws {
        let open = PaneGeometry.resolve(size: CGSize(width: 867, height: 669), hinge: 455...495, isRegular: true)
        let pages = try XCTUnwrap(DevicePagesLayout.pages(open))
        XCTAssertLessThanOrEqual(pages.head.upperBound, 455 - PaneGeometry.pageGap)
        XCTAssertGreaterThanOrEqual(pages.detail.lowerBound, 495 + PaneGeometry.pageGap)
        XCTAssertEqual(DevicePagesLayout.leading(open), PaneGeometry.landscapeLeading)
    }

    func testASetupStepIsOneColumnOnACompactWidth() {
        let folded = PaneGeometry.resolve(size: CGSize(width: 386, height: 678), isRegular: false)
        XCTAssertNil(DevicePagesLayout.pages(folded))
        XCTAssertEqual(DevicePagesLayout.leading(folded), PaneGeometry.foldedInset)
        XCTAssertNil(DevicePagesLayout.pages(nil))
        XCTAssertEqual(DevicePagesLayout.leading(nil), PaneGeometry.foldedInset)
    }

    // MARK: The analysis sheet

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testAnAnalysisTheReadingsMovedPastSaysSoInASentence() {
        let line = InsightWording.written(
            "2026-12-07T07:35:00Z", isCurrent: false, now: date("2026-12-10T15:00:00Z"),
            calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(line, "Written Mon, Dec 7. Newer data has arrived since.")
        XCTAssertEqual(InsightWording.title(isCurrent: false), "Last analysis")
    }

    func testTodaysAnalysisSaysWhenItWasWritten() {
        let line = InsightWording.written(
            "2026-12-10T11:05:00Z", isCurrent: true, now: date("2026-12-10T15:00:00Z"),
            calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(line?.replacingOccurrences(of: "\u{202F}", with: " "), "Written today at 6:05 AM.")
        XCTAssertEqual(InsightWording.title(isCurrent: true), "Today’s analysis")
    }

    func testAnUndatedAnalysisStillSaysItIsOld() {
        XCTAssertEqual(InsightWording.written(nil, isCurrent: false), "Newer data has arrived since this was written.")
        XCTAssertNil(InsightWording.written(nil, isCurrent: true))
    }

    func testAStaleAnalysisFromTodayKeepsTheTimeAndTheWarning() {
        let line = InsightWording.written(
            "2026-12-10T11:05:00Z", isCurrent: false, now: date("2026-12-10T15:00:00Z"),
            calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(line?.replacingOccurrences(of: "\u{202F}", with: " "),
                       "Written today at 6:05 AM. Newer data has arrived since.")
    }
}
