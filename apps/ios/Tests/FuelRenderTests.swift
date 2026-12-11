import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Renders Fuel in iPhone Duo's three poses and on an iPhone 18 Pro, light
/// and dark, from the fixture day (made-up numbers). Skipped unless
/// `COACH_SHOT_DIR` is set (`TEST_RUNNER_COACH_SHOT_DIR` for `xcodebuild
/// test`): a local design check, not a CI test.
@MainActor
final class FuelRenderTests: XCTestCase {
    private struct Pose {
        var name: String
        var window: CGSize
        var hinge: ClosedRange<CGFloat>?
        var band: ClosedRange<CGFloat>?
        var regular: Bool
        /// The rail beside the content, or nothing.
        var rail: CGFloat = 0
        /// A tab bar over the pane's foot (iPhone), or nothing.
        var bottomBar: CGFloat = 0
        /// The system bar draws the title (iPhone, the inner display portrait).
        var systemTitle = false
    }

    private let poses = [
        Pose(name: "duo-land", window: CGSize(width: 952, height: 670), hinge: 455 ... 495, regular: true, rail: 85),
        Pose(name: "duo-port", window: CGSize(width: 662, height: 941), band: 451 ... 491, regular: true, systemTitle: true),
        Pose(name: "duo-outer", window: CGSize(width: 458, height: 667), regular: false, rail: 72),
        Pose(name: "iphone18pro", window: CGSize(width: 402, height: 762), regular: false, bottomBar: 83, systemTitle: true),
    ]

    private var context: TodayCopyContext {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar)
    }

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["COACH_SHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("COACH_SHOT_DIR not set; renders are a local design check, not a CI test")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fixtureDay(logged: Bool = false) throws -> FuelDay {
        let body = try XCTUnwrap(FuelFixtures.body(for: logged ? "/api/fuel/entries" : "/api/fuel", query: [:]))
        if logged { return try JSONDecoder().decode(FuelLogged.self, from: Data(body.utf8)).day }
        return try JSONDecoder().decode(FuelDay.self, from: Data(body.utf8))
    }

    private func screen(_ day: FuelDay, pose: Pose, logged: FuelLoggedNote? = nil) -> some View {
        let context = self.context
        return GeometryReader { viewport in
            FuelScreen(day: day, pane: Self.pane(pose, size: viewport.size), context: context, logged: logged)
                .environment(\.drawsPageTitle, !pose.systemTitle)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
    }

    private static func pane(_ pose: Pose, size: CGSize) -> PaneGeometry {
        var pane = PaneGeometry.resolve(size: size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
        pane.bottomBar = pose.bottomBar
        return pose.systemTitle ? pane.underSystemTitle(true) : pane
    }

    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, name: String) throws {
        let host = UIHostingController(rootView: ZStack {
            Theme.Palette.canvas
            view.safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: pose.rail) }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .ignoresSafeArea())
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: pose.window))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.4))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: outputDirectory().appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    func testRenderFuelInEveryPose() throws {
        _ = try outputDirectory()
        let day = try fixtureDay()
        for pose in poses {
            for dark in [false, true] {
                try render(screen(day, pose: pose), pose: pose, dark: dark, name: "fuel-\(pose.name)-\(dark ? "dark" : "light")")
            }
        }
    }

    func testRenderAfterLoggingAndBeforeTargets() throws {
        _ = try outputDirectory()
        let logged = try fixtureDay(logged: true)
        let note = FuelLoggedNote(line: FuelCopy.loggedLine(items: 4, meal: .dinner), estimateId: "f-dinner")
        var empty = try fixtureDay()
        empty.profile = nil
        empty.target = nil
        empty.meals = []
        empty.totals = .zero
        empty.history = []
        for pose in poses {
            try render(screen(logged, pose: pose, logged: note), pose: pose, dark: false, name: "fuel-\(pose.name)-logged")
            try render(screen(empty, pose: pose), pose: pose, dark: false, name: "fuel-\(pose.name)-new")
        }
    }

    /// Renders a full-screen cover on a phone, with the status bar's inset
    /// above and the home indicator's below. A rail's placement (the system
    /// bar item) cannot be drawn here: it is checked by the UI tests
    /// (`CoverCloseUITests`) on the iPhone Duo simulator, whose cover display
    /// has a real rail.
    private func renderCover<V: View>(_ view: V, pose: Pose, dark: Bool, name: String) throws {
        let fold = FoldGeometry(width: pose.window.width - pose.rail, hinge: pose.hinge, height: pose.window.height, band: pose.band)
        let host = UIHostingController(rootView: view.environment(\.foldGeometry, fold).background(Theme.Palette.canvas))
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        host.traitOverrides.horizontalSizeClass = pose.regular ? .regular : .compact
        // A phone: the status bar's inset above and the home indicator's below.
        // Beside a rail: the rail, and nothing above or below.
        host.additionalSafeAreaInsets = pose.rail > 0
            ? UIEdgeInsets(top: 0, left: 0, bottom: 0, right: pose.rail)
            : UIEdgeInsets(top: pose.regular ? 24 : 59, left: 0, bottom: 34, right: 0)
        let window = UIWindow(frame: CGRect(origin: .zero, size: pose.window))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.4))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: outputDirectory().appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    func testRenderOnboardingAndSheetSteps() throws {
        _ = try outputDirectory()
        let saved = try fixtureDay().profile
        XCTAssertNotNil(saved, "the fixture day has no saved targets")
        for pose in poses where pose.name == "iphone18pro" {
            for dark in [false, true] {
                let suffix = "\(pose.name)-\(dark ? "dark" : "light")"
                try renderCover(FuelOnboardingView(current: nil) { _ in }, pose: pose, dark: dark, name: "fuel-first-run-\(suffix)")
                try renderCover(FuelOnboardingView(current: saved) { _ in }, pose: pose, dark: dark, name: "fuel-targets-\(suffix)")
                try renderCover(DeviceOnboardingView(mode: .preview) {}, pose: pose, dark: dark, name: "device-onboarding-\(suffix)")
            }
        }
    }
}
